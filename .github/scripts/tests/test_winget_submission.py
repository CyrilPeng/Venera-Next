from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch


SCRIPTS = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPTS))
import generate_winget_manifest as manifests
import submit_winget_manifest_pr as submission


class WingetSubmissionTests(unittest.TestCase):
    def submit(self):
        return submission.submit_manifest("CyrilPeng/winget-pkgs", "microsoft/winget-pkgs", "master",
                                          "cyrilpeng-veneranext-1.19.0", [], "1.19.0")

    def test_existing_pr_is_returned_without_overwriting_manual_manifest_edits(self):
        existing = {"html_url": "https://github.com/microsoft/winget-pkgs/pull/1"}
        with patch.object(submission, "gh_api", return_value=[existing]) as api:
            self.assertEqual(self.submit(), {"state": "review_pending", "url": existing["html_url"]})
            self.assertEqual(api.call_count, 1)

    def test_already_merged_version_does_not_create_a_branch_or_duplicate_pr(self):
        with patch.object(submission, "gh_api", side_effect=[[], [{"name": "1.19.0", "type": "dir"}]]) as api:
            result = self.submit()
            self.assertEqual(result["state"], "merged")
            self.assertTrue(result["url"].endswith("/VeneraNext/1.19.0"))
            self.assertEqual(api.call_count, 2)

    def test_other_contributor_pr_is_reused_only_when_it_contains_the_version_directory(self):
        candidate = {"number": 99, "html_url": "https://github.com/microsoft/winget-pkgs/pull/99"}
        replies = [[], [], {"items": [candidate]},
                   [{"filename": "manifests/c/CyrilPeng/VeneraNext/1.19.0/CyrilPeng.VeneraNext.yaml"}]]
        with patch.object(submission, "gh_api", side_effect=replies):
            self.assertEqual(self.submit(), {"state": "review_pending", "url": candidate["html_url"]})

    def test_new_version_submits_after_checks_and_propagates_api_failures(self):
        with patch.object(submission, "gh_api", side_effect=[[], [], {"items": []}]), \
                patch.object(submission, "create_or_update_branch") as create, \
                patch.object(submission, "create_pr", return_value="https://github.com/microsoft/winget-pkgs/pull/2"):
            self.assertEqual(self.submit()["state"], "review_pending")
            create.assert_called_once()
        with patch.object(submission, "gh_api", side_effect=submission.WingetPrError("API unavailable")), \
                patch.object(submission, "create_or_update_branch") as create:
            with self.assertRaisesRegex(submission.WingetPrError, "API unavailable"):
                self.submit()
            create.assert_not_called()

    def test_manifest_keeps_both_installation_scopes_and_original_asset_digest(self):
        sha = "A" * 64
        text = manifests.installer_manifest("1.19.0", sha, manifests.installer_url("1.19.0"), "2026-12-03")
        self.assertIn("Scope: user", text)
        self.assertIn("Scope: machine", text)
        self.assertIn("Custom: /CURRENTUSER /NORESTART", text)
        self.assertIn("Custom: /ALLUSERS /NORESTART", text)
        self.assertEqual(text.count(f"InstallerSha256: {sha}"), 2)
        self.assertEqual(text.count("ReleaseDate: 2026-12-03"), 2)
        for date in (None, "2026-12-03"):
            with tempfile.TemporaryDirectory() as temporary:
                directory = manifests.write_manifest_files(Path(temporary), "1.19.0", sha,
                                                           manifests.installer_url("1.19.0"), date, True)
                self.assertEqual(len(submission.manifest_files(directory.parents[4] / "manifests", "1.19.0")), 3)


if __name__ == "__main__":
    unittest.main()
