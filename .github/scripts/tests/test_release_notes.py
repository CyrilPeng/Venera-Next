import sys
from pathlib import Path
import unittest


sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from release_notes import release_notes_match, strip_harmonyos_installation_footer


SUMMARY = "### 新增\n\n- 更新提示保留返回入口。\n\n### 修复\n\n- 修复加载失败。"
FOOTER = (
    "鸿蒙安装指南 / HarmonyOS installation: "
    "[简体中文](https://github.com/CyrilPeng/Venera-Next/blob/v1.20.0/doc/distribution/harmonyos-reader.zh.md) · "
    "[English](https://github.com/CyrilPeng/Venera-Next/blob/v1.20.0/doc/distribution/harmonyos-reader.en.md)"
)


class ReleaseNotesTests(unittest.TestCase):
    def test_only_the_published_v122_correction_is_allowed(self):
        body = "在「设置 → 阅读」开启后，载入字幕。\n\n## Windows\n\n签名说明"
        original = "# 新年好\n# *Best wishes*\n\n## v1.22.0\n\n" + body
        current = ("<!-- VeneraNext: release greeting\n## v1.22.0 -->\n# 新年好\n# Best wishes\n\n"
                   + body.replace("阅读」", "阅读器 → 外挂漫画字幕（实验）」"))
        self.assertTrue(release_notes_match(current, original, "v1.22.0"))
        self.assertFalse(release_notes_match(current, original, "v1.22.1"))
        for altered in (current.replace("Best wishes", "Best"), current.replace("签名说明", ""),
                        current.replace("载入字幕", "其他功能"), current.replace("阅读器", "设置")):
            self.assertFalse(release_notes_match(altered, original, "v1.22.0"))

    def test_complete_footer_can_be_removed_for_stable_and_candidate_tags(self):
        for tag in ("v1.20.0", "v1.20.1-rc.1"):
            footer = FOOTER.replace("v1.20.0", tag)
            original = SUMMARY + "\n\n" + footer
            for text in (original, original.replace("\n", "\r\n") + "\r\n"):
                with self.subTest(tag=tag, crlf="\r" in text):
                    self.assertEqual(strip_harmonyos_installation_footer(text, tag), SUMMARY)
                    self.assertTrue(release_notes_match(SUMMARY, text, tag))
                    self.assertTrue(release_notes_match(text, text, tag))

    def test_new_summaries_cannot_gain_a_guide_footer(self):
        self.assertTrue(release_notes_match(SUMMARY, SUMMARY, "v1.20.0"))
        self.assertFalse(release_notes_match(SUMMARY + "\n\n" + FOOTER, SUMMARY, "v1.20.0"))

    def test_changed_summary_is_rejected_even_when_the_footer_is_removed(self):
        original = SUMMARY + "\n\n" + FOOTER
        for changed in (
            SUMMARY.replace("保留返回入口", "隐藏返回入口"),
            SUMMARY.split("\n\n### 修复", 1)[0],
            SUMMARY + "\n\n- 额外说明。",
            "\n".join(reversed(SUMMARY.splitlines())),
        ):
            for text in (changed, changed + "\n\n" + FOOTER):
                with self.subTest(text=text):
                    self.assertFalse(release_notes_match(text, original, "v1.20.0"))

    def test_partial_wrong_tag_and_unrelated_guides_are_not_ignored(self):
        for footer in (
            FOOTER.replace("v1.20.0", "v1.19.0"),
            FOOTER.replace("v1.20.0", "main"),
            FOOTER.replace("CyrilPeng/Venera-Next", "other/project"),
            FOOTER.replace("[English]", "[Other]"),
            FOOTER.split(" · ", 1)[0],
            FOOTER + " extra text",
        ):
            text = SUMMARY + "\n\n" + footer
            with self.subTest(footer=footer):
                self.assertEqual(strip_harmonyos_installation_footer(text, "v1.20.0"), text)
                self.assertFalse(release_notes_match(SUMMARY, text, "v1.20.0"))
                self.assertFalse(release_notes_match(text, SUMMARY + "\n\n" + FOOTER, "v1.20.0"))

    def test_only_the_last_complete_footer_is_removed(self):
        middle = SUMMARY + "\n\n" + FOOTER + "\n\n- 保留后续正文。"
        self.assertEqual(strip_harmonyos_installation_footer(middle, "v1.20.0"), middle)
        duplicated = SUMMARY + "\n\n" + FOOTER + "\n\n" + FOOTER
        self.assertEqual(strip_harmonyos_installation_footer(duplicated, "v1.20.0"), SUMMARY + "\n\n" + FOOTER)
        self.assertFalse(release_notes_match(SUMMARY, duplicated, "v1.20.0"))

    def test_markdown_links_and_installation_text_in_the_summary_are_preserved(self):
        summary = SUMMARY + "\n\n- [使用说明](https://example.test/guide)。\n- 鸿蒙升级时沿用原签名密钥。"
        self.assertEqual(strip_harmonyos_installation_footer(summary, "v1.20.0"), summary)
        self.assertEqual(strip_harmonyos_installation_footer(summary + "\n\n" + FOOTER, "v1.20.0"), summary)

    def test_empty_or_nontext_notes_cannot_pass(self):
        for actual, expected in (("", ""), ("", FOOTER), (None, SUMMARY), (SUMMARY, None)):
            with self.subTest(actual=actual, expected=expected):
                self.assertFalse(release_notes_match(actual, expected, "v1.20.0"))

    def test_guide_removal_requires_an_exact_release_tag(self):
        for tag in ("main", "v1.20", "v1.20.0/other", None):
            with self.subTest(tag=tag), self.assertRaisesRegex(ValueError, "exact release tag"):
                strip_harmonyos_installation_footer(SUMMARY + "\n\n" + FOOTER, tag)


if __name__ == "__main__":
    unittest.main()
