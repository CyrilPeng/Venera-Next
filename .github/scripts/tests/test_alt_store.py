import importlib.util
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[3]
spec = importlib.util.spec_from_file_location("alt_store", ROOT / "update_alt_store.py")
alt_store = importlib.util.module_from_spec(spec)
spec.loader.exec_module(alt_store)


class AltStoreTest(unittest.TestCase):
    def test_app_summary_keeps_messages_once_without_windows_or_html(self):
        tag = "v2.0.0"
        body = ("<!-- VeneraNext: release greeting\n## v2.0.0 -->\n# 祝好\n# Best wishes\n\n"
                "### Added\n- Read offline\n\n## Windows\n\n[Policy](https://example.org)")
        self.assertEqual(alt_store.altstore_description(tag, body.replace("\n", "\r\n")),
                         "祝好\nBest wishes\n\nv2.0.0\n\nAdded\n• Read offline")
        self.assertEqual(alt_store.altstore_description(tag, "## v2.0.0\n\n- C# (#123)\n\n## Windows\nDetails"),
                         "v2.0.0\n\n• C# (#123)")

    def test_repairing_an_older_release_keeps_the_newer_source_unchanged(self):
        data = {"apps": [{"version": "1.20.0", "versions": []}], "news": []}
        release = {"tag_name": "v1.19.0", "published_at": "2026-12-03T05:31:37Z", "assets": []}
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "source.json"
            original = json.dumps(data)
            path.write_text(original, encoding="utf-8")
            self.assertEqual(alt_store.update_json_file_release(path, release), "superseded")
            self.assertEqual(path.read_text(encoding="utf-8"), original)

    def test_tag_selection_rejects_drafts_and_prereleases_before_source_update(self):
        release = {"tag_name": "v1.19.0", "draft": False, "prerelease": False}
        for change in ({}, {"draft": True}, {"prerelease": True}, {"tag_name": "v1.18.6"}):
            with patch.object(alt_store, "urlopen"), patch.object(alt_store.json, "load", return_value=release | change):
                if change:
                    with self.assertRaises(RuntimeError):
                        alt_store.fetch_latest_release("CyrilPeng/venera-next", tag="v1.19.0")
                else:
                    self.assertEqual(alt_store.fetch_latest_release("CyrilPeng/venera-next", tag="v1.19.0"), release)
        with self.assertRaises(ValueError):
            alt_store.fetch_latest_release("CyrilPeng/venera-next", tag="v1.19.0-rc.1")

    def test_older_repair_preserves_a_newer_pending_source_pr(self):
        source = {"apps": [{"version": "1.18.6", "versions": []}]}
        pending = {"apps": [{"version": "1.20.0", "versions": []}]}
        release = {"tag_name": "v1.19.0", "published_at": "2026-12-03T05:31:37Z", "assets": []}
        with tempfile.TemporaryDirectory() as temporary:
            path = Path(temporary) / "source.json"
            original = json.dumps(source)
            path.write_text(original, encoding="utf-8")
            self.assertEqual(alt_store.update_json_file_release(path, release, pending_source=pending), "superseded")
            self.assertEqual(path.read_text(encoding="utf-8"), original)

    def test_update_removes_upstream_history_and_preserves_own_releases(self):
        own = "https://github.com/CyrilPeng/Venera-Next/releases/download/v1.8.0/app.ipa"
        upstream = "https://github.com/venera-app/venera/releases/download/v1.6.3/app.ipa"
        data = {"apps": [{"bundleIdentifier": "com.github.cyrilpeng.veneranext",
                          "versions": [{"version": "1.8.0", "downloadURL": own},
                                       {"version": "1.6.3", "downloadURL": upstream}]}],
                "news": [{"url": own}, {"url": upstream}]}
        release = {"tag_name": "v2.0.0", "published_at": "2026-09-28T00:00:00Z",
                   "assets": [{"name": "VeneraNext-ios-2.0.0.ipa", "size": 123,
                               "browser_download_url": own.replace("v1.8.0", "v2.0.0")}]}
        with tempfile.TemporaryDirectory() as temp:
            path = Path(temp) / "source.json"
            path.write_text(json.dumps(data), encoding="utf-8")
            alt_store.update_json_file_release(path, release)
            alt_store.update_json_file_release(path, release)
            updated = json.loads(path.read_text(encoding="utf-8"))
            self.assertEqual([x["version"] for x in updated["apps"][0]["versions"]],
                             ["2.0.0", "1.8.0"])
            self.assertEqual(len(updated["news"]), 2)

    def test_rejects_foreign_and_lookalike_urls(self):
        for url in ("https://github.com/venera-app/venera/releases/download/a.ipa",
                    "https://github.com.evil.test/CyrilPeng/venera-next/releases/a",
                    "https://github.com/CyrilPeng/venera-next-other/releases/a"):
            self.assertFalse(alt_store.is_project_release_url(url))

    def test_checked_in_source_only_distributes_project_releases(self):
        data = json.loads((ROOT / "alt_store.json").read_text(encoding="utf-8"))
        for app in data["apps"]:
            for entry in app["versions"]:
                self.assertTrue(alt_store.is_project_release_url(entry["downloadURL"]))
        for entry in data["news"]:
            self.assertTrue(alt_store.is_project_release_url(entry["url"]))
