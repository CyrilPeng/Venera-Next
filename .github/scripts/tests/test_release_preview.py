import sys
import unittest
from pathlib import Path
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import release_preview as preview


class ReleasePreviewTests(unittest.TestCase):
    def test_summary_is_scoped_to_the_configured_version_and_channel(self):
        notes = "### 新增\n\n- Example <text>"
        source = f"<!-- VeneraNext: release greeting -->\n# Hello\n\n{notes}"
        content = {"notes": notes, "greeting": ["Hello"]}
        with patch.object(preview, "app_preview", return_value={"installed": content, "update": content}):
            report = preview.channel_preview("v1.2.3", source)
            self.assertIn("Hello", report)
            self.assertIn("AltStore", report)
            self.assertIn("Example &lt;text&gt;", report)
            self.assertNotIn("Example <text>", report)
            self.assertNotIn("AltStore", preview.channel_preview("v1.2.3-rc.1", source))

    def test_loss_of_one_message_or_an_extra_installation_note_blocks_preview(self):
        source = "<!-- VeneraNext: release greeting -->\n# Hello\n\n- Change"
        content = {"greeting": ["Hello"], "notes": "- Change"}
        for channel in ("update", "installed"):
            for broken in ({"greeting": []}, {"notes": "- Change\n## Windows"}):
                result = {"update": content, "installed": content, channel: content | broken}
                with self.subTest(channel=channel, broken=broken), patch.object(preview, "app_preview", return_value=result):
                    with self.assertRaisesRegex(ValueError, f"App {channel}"):
                        preview.channel_preview("v1.2.3", source)

    def test_review_only_suggests_related_documents_and_needs_no_document_churn(self):
        self.assertEqual(preview.documentation_review(["test/reader_test.dart", "README.md"]), [])
        paths = ["tool/comic_subtitles/editor.py", "README.ko.md"]
        review = preview.documentation_review(paths)
        self.assertEqual(len(review), 1)
        self.assertIn("| README |", review[0])
        self.assertIn("tool/comic_subtitles/README.md", review[0])
        self.assertNotIn("doc/api/", review[0])

    def test_baseline_does_not_compare_a_tag_to_itself_or_a_newer_candidate(self):
        tags = "v1.9.0\nv1.10.0\nv1.11.0-rc.1\nv1.11.0\nv1.12.0\nv1.invalid"
        with patch.object(preview.subprocess, "check_output", return_value=tags):
            self.assertEqual(preview.baseline("v1.11.0", False), "v1.10.0")
            self.assertEqual(preview.baseline("v1.11.0", True), "v1.11.0")
            self.assertEqual(preview.baseline("v1.11.0-rc.2", False), "v1.10.0")
            self.assertIsNone(preview.baseline("v1.0.0", False))
