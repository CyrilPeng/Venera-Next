import sys
import unittest
from pathlib import Path


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from generate_update_index import build_index


class UpdateIndexTests(unittest.TestCase):
    def test_published_releases_keep_only_fields_used_by_the_app(self):
        stable = {
            "tag_name": "v1.20.0",
            "draft": False,
            "prerelease": False,
            "body": "### Fixes\n- Reader",
            "author": {"login": "not needed"},
            "assets": [
                {
                    "name": "VeneraNext-1.20.0-windows-installer.exe",
                    "state": "uploaded",
                    "size": 45,
                    "digest": "sha256:" + "a" * 64,
                    "browser_download_url": (
                        "https://github.com/CyrilPeng/Venera-Next/releases/"
                        "download/v1.20.0/VeneraNext-1.20.0-windows-installer.exe"
                    ),
                    "uploader": {"login": "not needed"},
                },
                {"name": "pending.exe", "state": "starter"},
            ],
        }
        draft = dict(stable, tag_name="v1.20.1", draft=True)
        preview = dict(stable, tag_name="v1.21.0-rc.1", prerelease=True, assets=[])
        result = build_index(stable, [draft, preview, stable])
        self.assertEqual(result["schemaVersion"], 1)
        self.assertEqual([r["tag_name"] for r in result["releases"]], [
            stable["tag_name"], preview["tag_name"]
        ])
        self.assertEqual(result["latest"]["body"], stable["body"])
        self.assertNotIn("author", result["latest"])
        self.assertEqual(result["latest"]["assets"], [{
            key: value for key, value in stable["assets"][0].items() if key != "uploader"
        }])

    def test_latest_must_be_a_published_stable_release(self):
        for draft, preview in [(True, False), (False, True)]:
            with self.assertRaises(ValueError):
                build_index({
                    "tag_name": "v1.20.0", "draft": draft, "prerelease": preview, "assets": [],
                }, [])
