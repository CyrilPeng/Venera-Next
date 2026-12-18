"""Reject generated packages and oversized binary blobs in new commits."""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import subprocess
import sys


BINARY_LIMIT = 2 * 1024 * 1024
FIXTURE_LIMIT = 64 * 1024
FIXTURE_DIRS = (
    "test/fixtures/",
    "packages/venera_native/test/fixtures/",
    "spec/comic-subtitles/fixtures/",
)
INSTALLERS = (
    ".aab", ".apk", ".appimage", ".appx", ".appxbundle", ".deb", ".dmg", ".exe",
    ".hap", ".hsp", ".ipa", ".msi", ".msix", ".msixbundle", ".pkg", ".pkg.tar.zst",
    ".rpm",
)
ARCHIVES = (
    ".7z", ".cb7", ".cbr", ".cbz", ".rar", ".tar", ".tar.bz2", ".tar.gz", ".tar.xz",
    ".tar.zst", ".tbz", ".tbz2", ".tgz", ".txz", ".tzst", ".zip",
)
BINARY_EXTENSIONS = (
    ".a", ".aar", ".avif", ".bin", ".bmp", ".dat", ".dll", ".flac", ".gif", ".gz",
    ".heic", ".icns", ".ico", ".jar", ".jpeg", ".jpg", ".lib", ".mkv", ".mov",
    ".mp3", ".mp4", ".o", ".otf", ".pdf", ".png", ".psd", ".so", ".sqlite",
    ".ttf", ".wav", ".webm", ".webp", ".woff", ".woff2", ".xz", ".zst",
)


def git(root: Path, *args: str, data: bytes | None = None) -> bytes:
    return subprocess.run(
        ["git", "-C", str(root), *args], input=data, stdout=subprocess.PIPE,
        check=True, timeout=60,
    ).stdout


def changed_blobs(diff: bytes):
    records = iter(diff.split(b"\0")[:-1])
    for header, path in zip(records, records, strict=True):
        fields = header.split()
        parents = len(fields[0]) - len(fields[0].lstrip(b":"))
        new_mode = fields[parents]
        oid = fields[-2]
        if new_mode in (b"100644", b"100755") and oid not in fields[parents + 1:-2]:
            yield path.decode("utf-8", "surrogateescape"), oid.decode("ascii")


def resolve_base(root: Path, base: str) -> str:
    try:
        return git(root, "rev-parse", "--verify", "--end-of-options", f"{base}^{{commit}}").decode().strip()
    except subprocess.CalledProcessError:
        if not re.fullmatch(r"[0-9a-f]{40}", base):
            raise
        # After an amend/force push, checkout's advertised refs may no longer
        # include event.before. Fetch that exact commit with its full ancestry;
        # a shallow base could make existing binaries look newly introduced.
        git(root, "fetch", "--no-tags", "origin", base)
        return git(root, "rev-parse", "--verify", "--end-of-options", f"{base}^{{commit}}").decode().strip()


def introduced_blobs(root: Path, base: str, head: str) -> dict[tuple[str, str], str]:
    base = resolve_base(root, base)
    head = git(root, "rev-parse", "--verify", "--end-of-options", f"{head}^{{commit}}").decode().strip()
    blobs = {}
    diff_args = ("diff-tree", "-r", "--raw", "-z", "--no-abbrev", "--no-commit-id", "--no-renames")
    for commit in git(root, "rev-list", "--reverse", "--topo-order", f"{base}..{head}").decode().splitlines():
        # A combined diff includes merge resolutions that differ from every
        # parent. Inherited content was reviewed in a parent or is in the base.
        for key in changed_blobs(git(root, *diff_args, "--root", "-c", commit)):
            blobs.setdefault(key, commit)
    # Also catch the final merge restoring a binary that main had removed.
    common = git(root, "merge-base", base, head).decode().strip()
    for key in changed_blobs(git(root, *diff_args, common, head)):
        blobs.setdefault(key, head)
    return blobs


def blob_sizes(root: Path, object_ids: set[str]) -> dict[str, int]:
    if not object_ids:
        return {}
    request = ("\n".join(sorted(object_ids)) + "\n").encode("ascii")
    result = git(root, "cat-file", "--batch-check=%(objectname) %(objecttype) %(objectsize)", data=request)
    sizes = {}
    for line in result.decode("ascii").splitlines():
        oid, kind, size = line.split()
        if kind != "blob":
            raise ValueError(f"Expected a Git blob for {oid}, found {kind}")
        sizes[oid] = int(size)
    return sizes


def has_binary_prefix(root: Path, oid: str) -> bool:
    # Match Git's usual NUL-byte heuristic for files with an unfamiliar suffix.
    with subprocess.Popen(
        ["git", "-C", str(root), "cat-file", "blob", oid],
        stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
    ) as process:
        try:
            assert process.stdout is not None
            prefix = process.stdout.read(8000)
            if len(prefix) != 8000:
                raise ValueError(f"Could not read the prefix of Git blob {oid}")
            return b"\0" in prefix
        finally:
            process.kill()


def check_range(root: Path, base: str, head: str) -> list[str]:
    blobs = introduced_blobs(root, base, head)
    sizes = blob_sizes(root, {oid for _, oid in blobs})
    violations = []
    for (path, oid), commit in blobs.items():
        size = sizes[oid]
        name = path.casefold()
        if name.endswith(INSTALLERS):
            reason = "安装包由 GitHub Actions 构建，请使用 Actions 附件或 Releases"
        elif name.endswith(ARCHIVES):
            if path.startswith(FIXTURE_DIRS) and size <= FIXTURE_LIMIT:
                continue
            reason = "归档应在构建时生成，仅允许指定测试目录中不超过 64 KiB 的测试归档"
        elif size > BINARY_LIMIT and (name.endswith(BINARY_EXTENSIONS) or has_binary_prefix(root, oid)):
            reason = "二进制文件超过 2 MiB，请压缩或改用独立素材仓库"
        else:
            continue
        violations.append(f"{commit[:12]} {path!r} ({size:,} bytes) — {reason}")
    return violations


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--base", required=True, help="Only examine commits not reachable from this revision")
    parser.add_argument("--head", default="HEAD", help="Last commit of the proposed change")
    args = parser.parse_args()
    try:
        violations = check_range(Path.cwd(), args.base, args.head)
    except (OSError, ValueError, subprocess.SubprocessError) as error:
        print(f"无法检查 Git 二进制文件：{error}", file=sys.stderr)
        return 1
    if violations:
        print("以下提交包含需要移出的二进制文件。请从列出的提交中移除后重新推送。", file=sys.stderr)
        for violation in violations:
            print(violation, file=sys.stderr)
        return 1
    print("Git 二进制文件检查通过。")
    return 0


if __name__ == "__main__":
    sys.exit(main())
