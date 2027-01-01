"""Preview the configured release using the actual channel formatters and app parsers."""

import argparse
import html
import json
import re
import shutil
import subprocess
from pathlib import Path

from release_channels import version_key
from release_notes import altstore_description, split_greeting
from release_version import load_release_config, release_tag
from validate_release import changelog_section, extract_release_notes, format_release_notes, read_text


def app_preview(tag: str, body: str) -> dict:
    dart = shutil.which("dart")
    if not dart:
        raise RuntimeError("Add the Dart SDK to PATH to preview the app's release notes")
    release = json.dumps({"tag_name": tag, "body": body})
    output = subprocess.check_output([dart, "tool/preview_release.dart"], input=release.encode("utf-8"))
    return json.loads(output)


def panel(title: str, text: str) -> str:
    return f"<details><summary>{title}</summary>\n\n<pre>{html.escape(text.strip())}</pre>\n\n</details>\n"


def channel_preview(tag: str, source: str) -> str:
    greeting, notes = split_greeting(source)
    body = format_release_notes(tag, source)
    app = app_preview(tag, body)
    for channel in ("update", "installed"):
        if app[channel] != {"greeting": greeting, "notes": notes}:
            raise ValueError(f"App {channel} text differs from CHANGELOG.md for {tag}")
    lines = [f"## {tag} · 更新说明预览", "", "**App 默认显示的寄语**", ""]
    lines.append("<br>\n".join(html.escape(line) for line in app["update"]["greeting"]) or "本版没有寄语。")
    lines.extend(["", panel("App 展开后的正文（已与安装后的更新日志核对）", app["update"]["notes"]),
                  panel("GitHub Release · Markdown", body)])
    if "-rc." not in tag:
        lines.append(panel("AltStore · 纯文本", altstore_description(tag, body)))
    return "\n".join(lines)


def baseline(tag: str, pending: bool) -> str | None:
    tags = subprocess.check_output(["git", "tag", "--merged", "HEAD", "--list", "v*"], encoding="utf-8")
    versions = [name for name in tags.splitlines() if re.fullmatch(r"v\d+\.\d+\.\d+", name)
                and (version_key(name) < version_key(tag) or (pending and name == tag))]
    return max(versions, key=version_key, default=None)


def documentation_review(changed: list[str]) -> list[str]:
    """Suggest relevant reviews. A fix need not change every related guide."""
    rules = [
        ("读者功能", ("lib/features/", "lib/components/"),
         ("README", "site/", "doc/user/", ".github/ISSUE_TEMPLATE/")),
        ("字幕阅读与制作", ("lib/features/reader/subtitles/", "spec/comic-subtitles/", "tool/comic_subtitles/"),
         ("README", "site/", "doc/user/comic_subtitles.", "tool/comic_subtitles/README.md")),
        ("漫画源接口", ("lib/features/comic_source/", "lib/foundation/js_engine", "assets/init.js"),
         ("doc/api/",)),
        ("安装和更新", ("windows/", "macos/", "linux/", "ios/", "android/", "ohos/", "lib/foundation/application_",
                    "lib/components/application_update", ".github/scripts/release_", ".github/workflows/main.yml"),
         ("README", "site/", "doc/distribution/", "doc/development/release_readiness.md")),
    ]
    rows = []
    for topic, sources, references in rules:
        if any(path.startswith(sources) and not path.endswith(".md") for path in changed):
            updated = [ref for ref in references if any(path.startswith(ref) for path in changed)]
            untouched = [ref for ref in references if ref not in updated]
            rows.append(f"| {topic} | {', '.join(updated) or '—'} | {', '.join(untouched) or '—'} |")
    return rows


def preview() -> str:
    tag = release_tag(load_release_config())
    document = read_text("CHANGELOG.md")
    draft = changelog_section(document, "未发布") or changelog_section(document, "Unreleased")
    result = [channel_preview(tag, extract_release_notes(tag))]
    if draft:
        greeting, notes = split_greeting(draft)
        result.append(panel("未发布草稿 · 不计入以上版本", "\n".join([*greeting, "", notes])))
    base = baseline(tag, bool(draft))
    if not base:
        result.append("缺少可对比的正式版标签，请手动核对相关说明。")
    else:
        changed = subprocess.check_output(["git", "diff", "--name-only", base, "--"], encoding="utf-8")
        rows = documentation_review(changed.splitlines())
        if rows:
            result += [f"### 自 {base} 以来需复核的说明", "",
                       "按功能变化核对内容，未变化的使用方式无需改写。", "",
                       "| 改动范围 | 已涉及的文档 | 其余可核对的文档 |", "| --- | --- | --- |", *rows]
    return "\n".join(result) + "\n"


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--output", type=Path, required=True)
    output = parser.parse_args().output
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_text(preview(), encoding="utf-8")
