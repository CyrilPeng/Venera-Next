import contextlib
import copy
import io
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_delivery as delivery


class ReleaseDeliveryTests(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.addCleanup(self.temporary.cleanup)
        self.root = Path(self.temporary.name)
        self.context = {"schema": 1, "source_commit": "a" * 40, "run_id": "77", "version": "1.2.3-rc.1", "build": 42}
        self.environ = {"GITHUB_ACTIONS": "true", "GITHUB_EVENT_NAME": "workflow_dispatch", "GITHUB_REF_TYPE": "branch",
                        "GITHUB_REF": "refs/heads/test/release", "GITHUB_REPOSITORY": delivery.REPOSITORY}
        self.paths = {name: self.root / name for name in ("linux~rc.deb", "app.ipa")}
        for name, path in self.paths.items():
            path.write_bytes(("Original compiler bytes " + name).encode())
        self.records = delivery.assets.file_records(self.paths.values())
        self.manifest = self.root / delivery.PROOF
        self.manifest.write_text("Source-bound compiler manifest")
        self.receipt = self.root / "receipt.json"
        self.remote = {"id": 99, "tag_name": "rehearsal-77-1", "target_commitish": "a" * 40,
                       "draft": True, "prerelease": True, "assets": [], "html_url": "https://example.invalid/release"}
        self.patches = [
            patch.object(delivery, "validate_inputs", return_value=(self.context, self.paths, self.records)),
            patch.object(delivery, "find_release", return_value=None),
            patch.object(delivery, "read_release", side_effect=lambda identifier: copy.deepcopy(self.remote)),
            patch.object(delivery, "gh", side_effect=lambda *args: json.dumps(self.remote)),
            patch.object(delivery, "upload_asset", side_effect=self.upload),
            patch.object(delivery, "download_files", return_value=2),
        ]
        self.mocks = [item.start() for item in self.patches]
        for item in self.patches:
            self.addCleanup(item.stop)

    def upload(self, identifier, path):
        self.assertEqual(identifier, 99)
        record = self.records[path.name]
        item = {"id": 100 + len(self.remote["assets"]), "name": path.name.replace("~", "."), "state": "uploaded",
                "size": record["bytes"], "digest": "sha256:" + record["sha256"]}
        self.remote["assets"].append(item)
        return item

    def test_interrupted_draft_recovers_the_same_original_assets_and_cleanup_is_repeatable(self):
        status = delivery.rehearse(self.root, self.root, self.manifest, self.receipt, self.environ, interrupt=True)
        self.assertEqual(status, delivery.INTERRUPTED)
        first = copy.deepcopy(self.remote["assets"][0])
        self.assertEqual(first["name"], "linux.rc.deb")
        self.assertEqual(delivery.rehearse(self.root, self.root, self.manifest, self.receipt, self.environ, resume=True), 0)
        self.assertEqual(self.remote["assets"][0], first)
        self.assertTrue(json.loads(self.receipt.read_text())["recovery_verified"])
        self.mocks[3].reset_mock()
        delivery.cleanup_rehearsal(self.receipt, self.environ)
        delivery.cleanup_rehearsal(self.receipt, self.environ)
        self.mocks[3].assert_called_once_with("api", "--method", "DELETE", f"repos/{delivery.REPOSITORY}/releases/99")

    def test_tag_dispatch_foreign_sources_and_public_releases_cannot_be_used_or_deleted(self):
        with self.assertRaisesRegex(ValueError, "branch dispatch"):
            delivery.rehearse(self.root, self.root, self.manifest, self.receipt,
                              self.environ | {"GITHUB_REF_TYPE": "tag"})
        self.mocks[3].assert_not_called()
        delivery.rehearse(self.root, self.root, self.manifest, self.receipt, self.environ, interrupt=True)
        for change in ({"draft": False}, {"target_commitish": "b" * 40}, {"tag_name": "v1.2.3"}):
            original = copy.deepcopy(self.remote)
            self.remote.update(change)
            self.mocks[3].reset_mock()
            with self.subTest(change=change), self.assertRaisesRegex(ValueError, "Rehearsal draft"):
                delivery.cleanup_rehearsal(self.receipt, self.environ)
            self.mocks[3].assert_not_called()
            self.remote = original

    def test_download_stream_rejects_bytes_that_disagree_with_uploaded_digest(self):
        self.upload(99, self.paths["app.ipa"])
        records = {"app.ipa": self.records["app.ipa"]}
        self.patches[-1].stop()
        for corrupted in (False, True):
            def run(command, **kwargs):
                kwargs["stdout"].write(b"Corrupt download" if corrupted else self.paths["app.ipa"].read_bytes())
                return subprocess.CompletedProcess(command, 0)
            with self.subTest(corrupted=corrupted), patch.object(delivery.subprocess, "run", side_effect=run):
                if corrupted:
                    with self.assertRaisesRegex(ValueError, "Downloaded bytes differ"):
                        delivery.download_files(self.remote, records)
                else:
                    self.assertEqual(delivery.download_files(self.remote, records), 1)

    def production_args(self, version="1.2.3"):
        tag = "v" + version
        self.remote.update(tag_name=tag, prerelease="-" in version, body="Original notes")
        expected = {"schema": 3, "tagged": True, "preview": False, "source_mode": "release_commit",
                    "distribution": "independent_beta", "release_commit": self.context["source_commit"],
                    "tag": tag, "version": version}
        notes = self.root / "notes.md"
        notes.write_text(self.remote["body"])
        inputs = (self.context | {"version": version}, self.paths, self.records, expected, {})
        self.enterContext(patch.object(delivery, "production_inputs", return_value=inputs))
        return self.root, self.root, self.root, self.manifest, notes, self.receipt, {}

    def test_draft_creation_uses_id_even_if_list_lags_and_first_reads_fail(self):
        args = self.production_args()
        self.patches[2].stop()  # Exercise the actual ID read, with only the GitHub CLI mocked.
        ref = {"ref": "refs/tags/v1.2.3", "object": {"sha": "c" * 40}}
        reads = []

        def api(*command):
            if command[-1].endswith("/git/ref/tags/v1.2.3"):
                return json.dumps(ref)
            if "POST" in command:
                self.assertIn("draft=true", command)
                self.assertIn("prerelease=false", command)
                self.assertIn("body=Original notes", command)
            else:
                self.assertEqual(command, ("api", f"repos/{delivery.REPOSITORY}/releases/99"))
                reads.append(command)
                if len(reads) == 1:
                    raise subprocess.CalledProcessError(1, command, output=b'{"status":"404"}')
                if len(reads) == 2:
                    raise subprocess.TimeoutExpired(command, 120)
            return json.dumps(self.remote)

        with patch.object(delivery.harmony, "git", return_value=b"c" * 40), \
                patch.object(delivery, "gh", side_effect=api) as github, patch.object(delivery.time, "sleep"):
            delivery.prepare_production(*args)
        self.mocks[1].assert_called_once_with("v1.2.3")
        self.assertEqual(sum("POST" in call.args for call in github.call_args_list), 1)
        self.assertEqual(len(self.remote["assets"]), 2)
        self.assertEqual(json.loads(self.receipt.read_text())["release_id"], 99)

    def test_failed_or_ambiguous_creation_is_never_retried(self):
        args = self.production_args("1.2.3-rc.1")
        ref = {"ref": "refs/tags/v1.2.3-rc.1", "object": {"sha": "a" * 40}}
        with patch.object(delivery.harmony, "git", return_value=b"a" * 40), \
                patch.object(delivery, "gh", side_effect=[json.dumps(ref), subprocess.TimeoutExpired("gh", 120)]) as github:
            with self.assertRaises(subprocess.TimeoutExpired):
                delivery.prepare_production(*args)
            self.assertEqual(github.call_count, 2)
            self.assertIn("prerelease=true", github.call_args.args)
            self.assertIn("make_latest=false", github.call_args.args)
        with patch.object(delivery.harmony, "git", return_value=b"b" * 40), \
                patch.object(delivery, "gh", return_value=json.dumps(ref)) as github:
            with self.assertRaisesRegex(ValueError, "Remote release tag"):
                delivery.prepare_production(*args)
            github.assert_called_once()
        self.mocks[4].assert_not_called()

    def test_retry_budget_and_non_transient_failures(self):
        self.patches[2].stop()
        with patch.object(delivery.time, "sleep") as sleep:
            self.mocks[3].side_effect = subprocess.CalledProcessError(1, "gh", output=b'{"status":"503"}')
            with self.assertRaisesRegex(ValueError, "ID 99 still unavailable"):
                delivery.read_release(99)
            self.assertEqual(self.mocks[3].call_count, 4)
            self.assertEqual(sleep.call_count, 3)
            sleep.reset_mock()
            self.mocks[3].side_effect = subprocess.CalledProcessError(1, "gh", output=b'{"status":"403"}')
            with self.assertRaises(subprocess.CalledProcessError):
                delivery.read_release(99)
            sleep.assert_not_called()

    def test_recovery_reuses_assets_and_rejects_substituted_draft_after_list_delay(self):
        args = self.production_args()
        original = self.upload(99, self.paths["app.ipa"])
        self.mocks[1].return_value = copy.deepcopy(self.remote)
        delivery.prepare_production(*args)
        self.assertEqual(self.remote["assets"][0], original)
        self.mocks[4].assert_called_once_with(99, self.paths["linux~rc.deb"])
        self.mocks[1].side_effect = [None, self.remote, self.remote | {"id": 123}]
        with patch.object(delivery.time, "sleep") as sleep, patch.object(delivery.harmony, "check_runtime", return_value=True):
            delivery.production(*args)
            sleep.assert_called_once()
            with self.assertRaisesRegex(ValueError, "Release ID differs"):
                delivery.production(*args, publish=True)
        self.mocks[3].assert_not_called()

    def test_mismatches_stop_before_upload_without_retry(self):
        args = self.production_args()
        for change, error in (({"target_commitish": "b" * 40}, "source commit"), ({"body": "edited"}, "notes differ"),
                              ({"tag_name": "v1.2.4"}, "tag changed"), ({"prerelease": True}, "channel differs")):
            self.mocks[1].return_value = self.remote | change
            with self.subTest(change=change), patch.object(delivery.time, "sleep") as sleep:
                with self.assertRaisesRegex(ValueError, error):
                    delivery.prepare_production(*args)
                sleep.assert_not_called()
        self.mocks[3].assert_not_called()
        self.mocks[4].assert_not_called()

    def test_already_published_release_is_verified_without_publishing_again(self):
        self.remote.update(tag_name="v1.2.3-rc.1", body="Original notes")
        for path in self.paths.values():
            self.upload(99, path)
        expected = {"schema": 3, "tagged": True, "preview": False, "source_mode": "release_commit",
                    "distribution": "independent_beta", "release_commit": "a" * 40,
                    "tag": self.remote["tag_name"], "version": self.context["version"]}
        notes = self.root / "notes.md"
        notes.write_text("Original notes")
        def publish(*args):
            self.assertIn("--latest=false", args)
            self.remote["draft"] = False
            return ""
        with patch.object(delivery, "production_inputs", return_value=(self.context, self.paths, self.records, expected, {})), \
                patch.object(delivery, "find_release", side_effect=lambda tag: copy.deepcopy(self.remote)), \
                patch.object(delivery.harmony, "check_runtime", return_value=True), \
                patch.object(delivery, "check_report"), patch.object(delivery, "gh", side_effect=publish) as github:
            for _ in range(2):
                delivery.production(self.root, self.root, self.root, self.manifest, notes, self.receipt, {},
                                    publish=True, security={})
            github.assert_called_once()
        self.assertEqual(json.loads(self.receipt.read_text())["state"], "published_verified")

    def test_production_accepts_only_the_original_notes_or_removal_of_the_legacy_guide(self):
        tag = "v1.2.3-rc.1"
        summary = "### 新增\n\n- 更新提示。"
        footer = (
            "鸿蒙安装指南 / HarmonyOS installation: "
            f"[简体中文](https://github.com/CyrilPeng/Venera-Next/blob/{tag}/doc/distribution/harmonyos-reader.zh.md) · "
            f"[English](https://github.com/CyrilPeng/Venera-Next/blob/{tag}/doc/distribution/harmonyos-reader.en.md)"
        )
        legacy = summary + "\n\n" + footer
        expected = {"schema": 3, "tagged": True, "preview": False, "source_mode": "release_commit",
                    "distribution": "independent_beta", "release_commit": "a" * 40,
                    "tag": tag, "version": self.context["version"]}
        self.remote.update(tag_name=tag, draft=False, prerelease=True)
        for path in self.paths.values():
            self.upload(99, path)
        notes = self.root / "notes.md"
        for original, actual, accepted in (
            (legacy, legacy, True), (legacy, summary, True), (summary, summary, True),
            (summary, legacy, False), (legacy, summary.replace("更新提示", "其他正文"), False),
            (legacy, summary + "\n\n" + footer.replace(tag, "main"), False),
        ):
            notes.write_text(original, encoding="utf-8")
            self.remote["body"] = actual
            with self.subTest(original=original, actual=actual), \
                    patch.object(delivery, "production_inputs", return_value=(self.context, self.paths, self.records, expected, {})), \
                    patch.object(delivery, "find_release", side_effect=lambda tag: copy.deepcopy(self.remote)), \
                    patch.object(delivery.harmony, "check_runtime", return_value=True), \
                    patch.object(delivery, "gh") as github:
                operations = (
                    lambda: delivery.prepare_production(self.root, self.root, self.root, self.manifest, notes, self.receipt, {}),
                    lambda: delivery.production(self.root, self.root, self.root, self.manifest, notes, self.receipt, {}, publish=True),
                )
                for operation in operations:
                    if accepted:
                        operation()
                    else:
                        with self.assertRaisesRegex(ValueError, "Release notes differ"):
                            operation()
                github.assert_not_called()

    def test_production_uses_the_real_runtime_policy_and_preserves_original_packages_without_a_report(self):
        for version, policy, ready in (("1.18.4", "optional", True), ("1.18.4-rc.1", "optional", True),
                                      ("1.18.4", "stable_required", False), ("1.18.4-rc.1", "required", False)):
            context = self.context | {"version": version, "build": 250}
            expected = {"schema": 3, "tagged": True, "preview": False, "source_mode": "release_commit",
                        "distribution": "bundled", "source_commit": "a" * 40, "release_commit": "a" * 40,
                        "tag": "v" + version, "version": version, "build": 250,
                        "guide_delivery": "repository", "runtime_acceptance": policy}
            paths = dict(self.paths)
            names = delivery.harmony.asset_names(version, guide_delivery="repository").values()
            for name in names:
                paths[name] = self.root / name
                paths[name].write_bytes(("Original compiler bytes " + name).encode())
            records = delivery.assets.file_records(paths.values())
            hap = {name: records[name] for name in names}
            self.remote.update(tag_name=expected["tag"], body="Original notes", draft=True, prerelease="-" in version,
                               assets=[{"id": 100 + index, "name": name, "state": "uploaded",
                                        "size": record["bytes"], "digest": "sha256:" + record["sha256"]}
                                       for index, (name, record) in enumerate(
                                           delivery.assets.github_file_records(records).items())])
            original_assets = copy.deepcopy(self.remote["assets"])
            notes = self.root / "notes.md"
            notes.write_text("Original notes")

            def publish(*args):
                self.assertEqual(args[:3], ("release", "edit", expected["tag"]))
                self.assertIn("--latest=false" if "-" in version else "--latest=true", args)
                self.remote["draft"] = False
                return ""

            with self.subTest(version=version, policy=policy), \
                    patch.object(delivery, "production_inputs", return_value=(context, paths, records, expected, hap)), \
                    patch.object(delivery, "find_release", side_effect=lambda tag: copy.deepcopy(self.remote)), \
                    patch.object(delivery.harmony, "read_remote_release", side_effect=lambda *args, **kwargs: copy.deepcopy(self.remote)), \
                    patch.object(delivery.harmony, "gh") as runtime_github, \
                    patch.object(delivery, "check_report"), patch.object(delivery, "gh", side_effect=publish) as github, \
                    contextlib.redirect_stdout(io.StringIO()):
                delivery.prepare_production(self.root, self.root, self.root, self.manifest, notes, self.receipt,
                                            {}, security={})
                for _ in range(2):
                    delivery.production(self.root, self.root, self.root, self.manifest, notes, self.receipt,
                                        {}, publish=True, security={})
                receipt = json.loads(self.receipt.read_text())
                self.assertEqual(receipt["ready"], ready)
                self.assertEqual(receipt["published"], ready)
                self.assertEqual(receipt["state"], "published_verified" if ready else "acceptance_pending")
                self.assertEqual(self.remote["assets"], original_assets)
                self.assertEqual(github.call_count, 1 if ready else 0)
                runtime_github.assert_not_called()


if __name__ == "__main__":
    unittest.main()
