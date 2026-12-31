import copy
import hashlib
import json
import re
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import release_channels as channels


def release(tag="v1.19.0", content=b"installer"):
    name = f"VeneraNext-{tag[1:]}-windows-installer.exe"
    return {
        "tag_name": tag, "draft": False, "prerelease": "-" in tag,
        "published_at": "2026-12-03T05:31:37Z",
        "assets": [{"name": name, "state": "uploaded", "size": len(content),
                    "digest": f"sha256:{hashlib.sha256(content).hexdigest()}",
                    "browser_download_url": f"https://github.com/{channels.REPOSITORY}/releases/download/{tag}/{name}"}],
    }


def index(tag="v1.19.0"):
    return {"schemaVersion": 1, "latest": {"tag_name": tag, "draft": False, "prerelease": False},
            "releases": []}


class ReleaseChannelTests(unittest.TestCase):
    def test_metadata_binds_the_published_tag_and_original_release_date(self):
        data = channels.release_metadata(release(), "v1.19.0")
        self.assertEqual(data["release_date"], "2026-12-03")
        self.assertEqual(data["stable"], "true")
        self.assertEqual(channels.release_metadata(release("v1.20.0-rc.1"), "v1.20.0-rc.1")["stable"], "false")
        for change in ({"draft": True}, {"prerelease": True}, {"tag_name": "v1.18.6"}, {"assets": None}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                channels.release_metadata(release() | change, "v1.19.0")
        for tag in ("main", "v1.19.0\n", "v1.19.0/other", None):
            with self.subTest(tag=tag), self.assertRaises(ValueError):
                channels.version_key(tag)

    def test_installer_checks_bytes_size_name_and_official_asset(self):
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / release()["assets"][0]["name"]
            path.write_bytes(b"installer")
            channels.verify_installer(release(), path)
            for change in ({"digest": "sha256:" + "0" * 64}, {"size": 10}, {"state": "new"},
                           {"browser_download_url": "https://example.com/package.exe"}):
                broken = release()
                broken["assets"][0].update(change)
                with self.subTest(change=change), self.assertRaises(ValueError):
                    channels.verify_installer(broken, path)
            broken = release()
            broken["assets"].append(copy.deepcopy(broken["assets"][0]))
            with self.assertRaises(ValueError):
                channels.verify_installer(broken, path)
            path.write_bytes(b"different")
            with self.assertRaises(ValueError):
                channels.verify_installer(release(), path)

    def test_site_verification_accepts_the_target_and_newer_stable_versions(self):
        self.assertEqual(channels.verify_site_index(index(), "v1.19.0"), "v1.19.0")
        self.assertEqual(channels.verify_site_index(index("v1.20.0"), "v1.19.0"), "v1.20.0")
        preview = index()
        preview["releases"] = [{"tag_name": "v1.20.0-rc.1", "draft": False, "prerelease": True}]
        self.assertEqual(channels.verify_site_index(preview, "v1.20.0-rc.1"), "v1.20.0-rc.1")
        with self.assertRaises(ValueError):
            channels.verify_site_index(index("v1.18.6"), "v1.19.0")
        with self.assertRaises(ValueError):
            channels.verify_site_index(index("v1.20.0-rc.1"), "v1.19.0")
        preview["releases"][0]["prerelease"] = False
        with self.assertRaises(ValueError):
            channels.verify_site_index(preview, "v1.20.0-rc.1")
        for broken in ([], {}, index() | {"schemaVersion": 2}, index() | {"latest": None},
                       index() | {"latest": {"draft": False, "prerelease": True}}):
            with self.subTest(index=broken), self.assertRaises(ValueError):
                channels.verify_site_index(broken, "v1.19.0")

    def test_edited_notes_must_reach_both_index_paths_for_the_same_tag(self):
        current = release() | {"body": "## v1.19.0\r\nNew greeting"}
        digest = channels.release_metadata(current, "v1.19.0")["notes_sha256"]
        entry = current | {"body": current["body"].replace("\r\n", "\n")}
        site = index() | {"latest": entry, "releases": [entry.copy()]}
        self.assertEqual(channels.verify_site_index(site, "v1.19.0", digest), "v1.19.0")
        with self.assertRaisesRegex(ValueError, "does not include"):
            channels.verify_site_index(site | {"releases": []}, "v1.19.0", digest)
        self.assertEqual(channels.verify_site_index(index("v1.20.0"), "v1.19.0", digest), "v1.20.0")
        for stale in (site["latest"], site["releases"][0]):
            with patch.dict(stale, body="Older text"), self.assertRaisesRegex(ValueError, "different release notes"):
                channels.verify_site_index(site, "v1.19.0", digest)

    def test_report_keeps_pending_review_separate_and_surfaces_partial_failure(self):
        results = {"metadata": {"result": "success"}, "website": {"result": "success"},
                   "altstore": {"result": "success", "outputs": {"state": "current", "url": "https://example.com/source"}},
                   "winget": {"result": "success", "outputs": {"state": "review_pending", "url": "https://github.com/microsoft/winget-pkgs/pull/1"}}}
        report = channels.channel_report("v1.19.0", results, website_version="v1.19.0")
        self.assertTrue(report["success"])
        self.assertEqual(report["channels"][-1]["state"], "review_pending")
        self.assertIn("等待审核", channels.report_markdown(report))
        for failure in ({"result": "failure"}, {"result": "skipped"},
                        {"result": "success", "outputs": {"state": "review_pending"}}):
            report = channels.channel_report("v1.19.0", results | {"winget": failure}, website_version="v1.19.0")
            self.assertFalse(report["success"])
            self.assertEqual(report["channels"][0]["state"], "published")
            self.assertEqual(report["channels"][-1]["state"], "failed")
        self.assertFalse(channels.channel_report("v1.19.0", results)["success"])
        preview = results | {"altstore": {"result": "skipped"}, "winget": {"result": "skipped"}}
        self.assertTrue(channels.channel_report("v1.20.0-rc.1", preview, website_version="v1.20.0-rc.1")["success"])

    def test_dispatch_uses_main_and_binds_its_report_to_the_new_run(self):
        run = {"id": 20, "display_title": "发布后渠道同步 v1.19.0", "status": "queued"}
        responses = [{"workflow_runs": []}, None, {"workflow_runs": [run]},
                     run | {"status": "completed", "conclusion": "success"}]
        with tempfile.TemporaryDirectory() as temporary, patch.object(channels, "gh_api", side_effect=responses) as api:
            output = Path(temporary) / "output"
            channels.dispatch_channels("v1.19.0", output, attempts=1)
            self.assertEqual(api.call_args_list[1].args[1:],
                             ("POST", {"ref": "main", "inputs": {"tag": "v1.19.0"}}))
            self.assertIn("run_id=20", output.read_text())

    def test_dispatch_reuses_active_work_and_preserves_the_failed_run_link(self):
        run = {"id": 10, "display_title": "发布后渠道同步 v1.19.0", "status": "in_progress"}
        responses = [{"workflow_runs": [run]}, run | {"status": "completed", "conclusion": "failure"}]
        with tempfile.TemporaryDirectory() as temporary, patch.object(channels, "gh_api", side_effect=responses) as api:
            output = Path(temporary) / "output"
            with self.assertRaisesRegex(RuntimeError, "failure"):
                channels.dispatch_channels("v1.19.0", output, attempts=1)
            self.assertEqual(api.call_count, 2)
            self.assertIn("run_id=10", output.read_text())

    def test_normal_and_recovery_release_both_wait_for_the_same_channel_action(self):
        root = SCRIPTS.parents[1]
        for workflow, dependency in (("main.yml", "needs: Release"), ("resume-release.yml", "needs: [source, resume]")):
            text = (root / ".github/workflows" / workflow).read_text(encoding="utf-8")
            job = re.search(r"^  Channels:\n(.*?)(?=^  \w+:|\Z)", text, re.MULTILINE | re.DOTALL).group(1)
            self.assertIn(dependency, job)
            self.assertIn("actions: write", job)
            self.assertIn("uses: ./.github/actions/release-channels", job)
            self.assertIn("name: release-channel-report", text)


if __name__ == "__main__":
    unittest.main()
