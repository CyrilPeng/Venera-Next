import argparse
import json
import os
import re
import sys
from pathlib import Path

from release_notes import github_version_section
from release_version import (
    ReleaseVersionError,
    check_release_files,
    load_release_config,
    release_tag,
)


def fail(message: str) -> None:
    print(f"::error::{message}")
    raise SystemExit(1)


def read_text(path: str) -> str:
    return Path(path).read_text(encoding="utf-8")


def changelog_section(text: str, tag: str) -> str | None:
    pattern = (
        rf"^##[^\S\r\n]+{re.escape(tag)}[^\S\r\n]*$\n"
        r"(?P<body>.*?)(?=^##[^\S\r\n]+|\Z)"
    )
    match = re.search(pattern, text, re.MULTILINE | re.DOTALL)
    return match.group("body").strip() if match else None


def extract_release_notes(tag: str) -> str:
    body = changelog_section(read_text("CHANGELOG.md"), tag)
    if body is None:
        fail(f"CHANGELOG.md does not contain a section for {tag}")
    if not body:
        fail(f"CHANGELOG.md section for {tag} is empty")
    return body


def format_release_notes(tag: str, notes: str) -> str:
    windows = ""
    if tag == "v1.22.0":
        windows = (
            "本版 Windows 主程序和安装器未签名。请从本页下载，可在附件列表核对 SHA-256。\n\n"
            "The Windows app and installer are unsigned for this release. "
            "Download them here and check the SHA-256 digests under Assets.\n\n"
        )
    return (
        f"{github_version_section(tag, notes)}\n\n## Windows\n\n{windows}"
        "[代码签名政策 / Code signing policy](https://cyrilpeng.github.io/Venera-Next/code-signing/)\n"
    )


def validate_installation_guides() -> None:
    try:
        policy = json.loads(read_text(".github/harmonyos-next.json"))
    except FileNotFoundError:
        return
    if (policy.get("guide_delivery") != "repository"
            or policy.get("distribution") == "independent_beta"):
        return
    for language in ("zh", "en"):
        path = f"doc/distribution/harmonyos-reader.{language}.md"
        if not read_text(path).strip():
            fail(f"Installation guide is empty: {path}")


def validate_source_api_docs() -> None:
    pending = re.compile(
        r"(?:待|未)发布|\bunreleased\b|commit\s*测试包|\bcommit (?:test )?build\b", re.I
    )
    for name in ("comic_source", "js"):
        for lang in ("zh", "en"):
            path = f"doc/api/{name}.{lang}.md"
            for number, line in enumerate(read_text(path).splitlines(), 1):
                if pending.search(line):
                    fail(f"{path}:{number}: review pending API wording before release: {line.strip()}")


def validate_pubspec_version(tag: str) -> None:
    try:
        check_release_files(tag)
    except ReleaseVersionError as error:
        fail(str(error))


def validate_flutter_rust_bridge_lock() -> None:
    text = read_text("pubspec.lock")
    entry = re.search(
        r"^  flutter_rust_bridge:\s*\n(?P<body>(?:[ ]{4,}[^\n]*\n?)+)",
        text,
        re.MULTILINE,
    )
    body = entry.group("body") if entry else ""
    # Pub can label an identical direct dependency/override as direct main.
    # Check the selected package and version, not that serialization detail.
    direct = re.search(r'^    dependency: "?direct (?:main|overridden)"?\s*$', body, re.MULTILINE)
    version = re.search(r'^    version: "2\.11\.1"\s*$', body, re.MULTILINE)
    if not direct or not version:
        fail("pubspec.lock must lock direct flutter_rust_bridge version 2.11.1")


def validate_windows_installer_metadata() -> None:
    expected = "UninstallDisplayName={#MyAppName}"
    for path in ("windows/build.iss", "windows/build_arm64.iss"):
        text = read_text(path)
        if expected not in text.splitlines():
            fail(f"{path} must set {expected} so Windows shows a stable app name")
        section = ""
        launch_entries = 0
        for line in text.splitlines():
            line = line.strip()
            if not line or line.startswith(";"):
                continue
            if line.startswith("[") and line.endswith("]"):
                section = line.lower()
                continue
            if section != "[run]" or not re.match(
                r'^Filename:\s*"\{app\}\\\{#MyAppExeName\}"\s*;', line, re.IGNORECASE
            ):
                continue
            launch_entries += 1
            flags = re.search(r"(?:^|;)\s*Flags:\s*([^;]+)", line, re.IGNORECASE)
            if flags is None or not {"nowait", "postinstall", "skipifsilent"}.issubset(
                flags.group(1).lower().split()
            ):
                fail(f"{path} must skip launching the app during silent installation")
        if launch_entries != 1:
            fail(f"{path} must contain exactly one post-install app launch entry")


def main() -> None:
    parser = argparse.ArgumentParser()
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--tag")
    mode.add_argument(
        "--build-only",
        action="store_true",
        help="validate configured metadata for a non-release branch build",
    )
    parser.add_argument("--write-notes")
    args = parser.parse_args()

    if args.build_only:
        if args.write_notes:
            parser.error("--write-notes requires a release tag, not --build-only")
        if os.environ.get("GITHUB_REF_TYPE") == "tag" or os.environ.get(
            "GITHUB_REF", ""
        ).startswith("refs/tags/"):
            fail("Tag builds must validate the release tag without --build-only")
        try:
            tag = release_tag(load_release_config())
        except ReleaseVersionError as error:
            fail(str(error))
    else:
        tag = (
            args.tag if args.tag is not None else os.environ.get("GITHUB_REF_NAME", "")
        ).strip()
    if not re.fullmatch(r"v\d+\.\d+\.\d+(?:-rc\.\d+)?", tag):
        fail(f"Release tag must look like v1.2.3 or v1.2.3-rc.1, got {tag!r}")

    validate_pubspec_version(tag)
    validate_flutter_rust_bridge_lock()
    validate_windows_installer_metadata()
    if not args.build_only and "-rc." not in tag:
        validate_source_api_docs()
    try:
        notes = format_release_notes(tag, extract_release_notes(tag))
    except ValueError as error:
        fail(f"CHANGELOG.md {tag}: {error}")

    if args.write_notes:
        validate_installation_guides()
        Path(args.write_notes).write_text(notes, encoding="utf-8")

    kind = "Build" if args.build_only else "Release"
    print(f"{kind} metadata for {tag} is valid")


if __name__ == "__main__":
    main()
