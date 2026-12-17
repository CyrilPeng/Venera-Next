"""Project only the fields the updater needs from official GitHub Releases."""

from __future__ import annotations

import argparse
import json
from pathlib import Path


def _public_release(release: dict) -> dict:
    tag = release.get("tag_name")
    if (
        not isinstance(tag, str) or not tag
        or release.get("draft") is not False
        or type(release.get("prerelease")) is not bool
        or not isinstance(release.get("assets"), list)
    ):
        raise ValueError("Expected a published GitHub Release")
    return {
        "tag_name": tag,
        "draft": False,
        "prerelease": release["prerelease"],
        "body": release.get("body") or "",
        "assets": [
            {key: asset.get(key) for key in (
                "name", "state", "size", "digest", "browser_download_url"
            )}
            for asset in release["assets"]
            if asset.get("state") == "uploaded"
        ],
    }


def build_index(latest: dict, recent: list[dict]) -> dict:
    stable = _public_release(latest)
    if stable["prerelease"]:
        raise ValueError("Expected a stable release from GitHub's latest endpoint")
    if not isinstance(recent, list):
        raise ValueError("Expected a GitHub Releases list")
    return {
        "schemaVersion": 1,
        "latest": stable,
        "releases": [
            stable,
            *(
                _public_release(release) for release in recent
                if release.get("draft") is False
                and release.get("tag_name") != stable["tag_name"]
            ),
        ],
    }


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--latest", required=True, type=Path)
    parser.add_argument("--recent", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    index = build_index(
        json.loads(args.latest.read_bytes()),
        json.loads(args.recent.read_bytes()),
    )
    args.output.write_bytes((json.dumps(index, ensure_ascii=False) + "\n").encode("utf-8"))


if __name__ == "__main__":
    main()
