"""Validate published releases and report the outcome of channel synchronization."""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import re
import time
from datetime import datetime
from pathlib import Path
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from generate_winget_manifest import expected_installer_name, installer_sha256
from submit_winget_manifest_pr import gh_api


REPOSITORY = "CyrilPeng/Venera-Next"
SITE_URL = "https://cyrilpeng.github.io/Venera-Next/"
TAG = re.compile(r"v(\d+)\.(\d+)\.(\d+)(?:-rc\.(\d+))?")


def version_key(tag: str) -> tuple[int, ...]:
    match = TAG.fullmatch(tag) if isinstance(tag, str) else None
    if match is None:
        raise ValueError("Expected a release tag such as v1.19.0 or v1.19.1-rc.1")
    major, minor, patch, candidate = match.groups()
    return (
        int(major), int(minor), int(patch),
        int(candidate is None), int(candidate or 0),
    )


def notes_digest(release: dict) -> str:
    body = release.get("body", "")
    if body is None:
        body = ""
    if not isinstance(body, str):
        raise ValueError("Invalid release notes")
    return hashlib.sha256(body.replace("\r\n", "\n").encode("utf-8")).hexdigest()


def release_metadata(release: dict, tag: str) -> dict:
    version_key(tag)
    stable = "-" not in tag
    if (
        release.get("tag_name") != tag
        or release.get("draft") is not False
        or release.get("prerelease") is not (not stable)
        or not isinstance(release.get("assets"), list)
    ):
        raise ValueError("Channel synchronization requires the matching published release")
    published = datetime.strptime(release["published_at"], "%Y-%m-%dT%H:%M:%SZ")
    return {
        "tag": tag,
        "version": tag[1:],
        "stable": str(stable).lower(),
        "notes_sha256": notes_digest(release),
        "release_date": published.strftime("%Y-%m-%d"),
        "release_url": f"https://github.com/{REPOSITORY}/releases/tag/{tag}",
    }


def verify_installer(release: dict, installer: Path) -> None:
    tag = release["tag_name"]
    metadata = release_metadata(release, tag)
    if metadata["stable"] != "true":
        raise ValueError("WinGet submissions require a stable release")
    name = expected_installer_name(metadata["version"])
    assets = [asset for asset in release["assets"] if asset.get("name") == name]
    if len(assets) != 1 or installer.name != name:
        raise ValueError("Expected exactly one matching Windows installer")
    asset = assets[0]
    expected_url = f"https://github.com/{REPOSITORY}/releases/download/{tag}/{name}"
    if (
        asset.get("state") != "uploaded"
        or str(asset.get("browser_download_url", "")).lower() != expected_url.lower()
        or type(asset.get("size")) is not int
        or asset["size"] <= 0
        or installer.stat().st_size != asset["size"]
        or asset.get("digest") != f"sha256:{installer_sha256(installer).lower()}"
    ):
        raise ValueError("Windows installer does not match the published asset and SHA-256")


def verify_site_index(index: dict, tag: str, notes_sha256: str | None = None) -> str:
    target = version_key(tag)
    if not isinstance(index, dict) or not isinstance(index.get("latest"), dict):
        raise ValueError("Expected a website update index")
    latest = index.get("latest", {})
    if (
        index.get("schemaVersion") != 1
        or latest.get("draft") is not False
        or latest.get("prerelease") is not False
    ):
        raise ValueError("The website must provide a public stable update index")
    latest_tag = latest.get("tag_name", "")
    newest = version_key(latest_tag)
    if "-" in latest_tag:
        raise ValueError("The website's latest version must be a stable release")
    releases = index.get("releases", [])
    if not isinstance(releases, list) or any(not isinstance(item, dict) for item in releases):
        raise ValueError("Expected the website's releases list")
    if notes_sha256 is not None:
        # Both the stable and prerelease paths can include this version. A
        # repaired older release may have aged out of the recent list.
        if latest_tag == tag and not any(entry.get("tag_name") == tag for entry in releases):
            raise ValueError(f"The website's releases list does not include {tag}")
        for entry in [latest, *releases]:
            if entry.get("tag_name") == tag and notes_digest(entry) != notes_sha256:
                raise ValueError(f"The website still has different release notes for {tag}")
    if newest >= target:
        return latest_tag
    if any(
        item.get("tag_name") == tag and item.get("draft") is False
        and item.get("prerelease") is ("-" in tag)
        for item in releases
    ):
        return tag
    raise ValueError(f"The website update index has not included {tag}")


def verify_website(tag: str, notes_sha256: str) -> str:
    if not re.fullmatch(r"[0-9a-f]{64}", notes_sha256):
        raise ValueError("Missing the GitHub release notes digest")
    for attempt in range(6):
        request = Request(
            f"{SITE_URL}update-releases.json?release={tag}&check={time.time_ns()}",
            headers={"Cache-Control": "no-cache", "User-Agent": "VeneraNext-release-channels"},
        )
        try:
            with urlopen(request, timeout=15) as response:
                return verify_site_index(json.load(response), tag, notes_sha256)
        except (OSError, ValueError):
            if attempt == 5:
                raise
            time.sleep(5)
    raise RuntimeError("Website verification did not finish")


def dispatch_channels(tag: str, github_output: Path, *, attempts: int = 160) -> None:
    version_key(tag)
    title = f"发布后渠道同步 {tag}"
    endpoint = f"repos/{REPOSITORY}/actions/workflows/release_channels.yml"
    query = urlencode({"branch": "main", "event": "workflow_dispatch", "per_page": 30})

    def runs() -> list[dict]:
        return gh_api(f"{endpoint}/runs?{query}")["workflow_runs"]

    previous = runs()
    active = next((run for run in previous
                   if run.get("display_title") == title and run["status"] != "completed"), None)
    if active is None:
        previous_ids = {run["id"] for run in previous}
        gh_api(f"{endpoint}/dispatches", "POST", {"ref": "main", "inputs": {"tag": tag}})
        for attempt in range(20):
            active = next((run for run in runs()
                           if run["id"] not in previous_ids and run.get("display_title") == title), None)
            if active is not None:
                break
            time.sleep(3)
        if active is None:
            raise RuntimeError("Could not find the dispatched channel workflow")
    run_id = active["id"]
    run_url = f"https://github.com/{REPOSITORY}/actions/runs/{run_id}"
    with github_output.open("a", encoding="utf-8") as output:
        output.write(f"run_id={run_id}\nrun_url={run_url}\n")
    print(run_url, flush=True)
    for attempt in range(attempts):
        run = gh_api(f"repos/{REPOSITORY}/actions/runs/{run_id}")
        if run["status"] == "completed":
            if run["conclusion"] != "success":
                raise RuntimeError(f"Channel synchronization finished with {run['conclusion']}: {run_url}")
            return
        time.sleep(15)
    raise RuntimeError(f"Channel synchronization is still pending: {run_url}")


def channel_report(tag: str, results: dict, *, website_version: str = "") -> dict:
    release_url = f"https://github.com/{REPOSITORY}/releases/tag/{tag}"
    metadata_ok = results.get("metadata", {}).get("result") == "success"
    rows = [{"name": "GitHub Release", "state": "published" if metadata_ok else "failed",
             "url": release_url}]
    website_ok = results.get("website", {}).get("result") == "success" and bool(website_version)
    rows.append({"name": "官网及更新清单", "state": "synchronized" if website_ok else "failed",
                 "url": SITE_URL, "version": website_version})
    for key, name in (("altstore", "AltStore"), ("winget", "WinGet")):
        job = results.get(key, {})
        outputs = job.get("outputs", {})
        if metadata_ok and "-" in tag and job.get("result") == "skipped":
            state = "prerelease"
        elif job.get("result") == "success" and outputs.get("state") in {
            "current", "superseded", "review_pending", "merged",
        } and outputs.get("url"):
            state = outputs["state"]
        else:
            state = "failed"
        rows.append({"name": name, "state": state, "url": outputs.get("url", "")})
    return {"tag": tag, "channels": rows,
            "success": all(row["state"] != "failed" for row in rows)}


def report_markdown(report: dict) -> str:
    labels = {
        "published": "已公开", "synchronized": "已同步", "current": "已同步",
        "superseded": "已有较新版本", "review_pending": "已提交，等待审核",
        "merged": "已合并，公共源待核对", "prerelease": "预发布版本", "failed": "失败",
    }
    lines = [f"## {report['tag']} 渠道同步\n", "| 渠道 | 状态 | 入口 |",
             "| --- | --- | --- |"]
    for row in report["channels"]:
        url = row["url"]
        link = f"[查看]({url})" if url else "—"
        version = f"（{row['version']}）" if row.get("version") else ""
        lines.append(f"| {row['name']} | {labels[row['state']]}{version} | {link} |")
    lines.append("\nWinGet 的微软审核和公共源收录进度按 PR 的实际状态跟进。\n")
    if report.get("run_url"):
        lines.append(f"[本次渠道同步运行记录]({report['run_url']})\n")
    return "\n".join(lines)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="command", required=True)
    metadata = commands.add_parser("metadata")
    metadata.add_argument("--tag", required=True)
    metadata.add_argument("--release", required=True, type=Path)
    metadata.add_argument("--github-output", required=True, type=Path)
    installer = commands.add_parser("verify-installer")
    installer.add_argument("--release", required=True, type=Path)
    installer.add_argument("--installer", required=True, type=Path)
    report = commands.add_parser("report")
    report.add_argument("--tag", required=True)
    report.add_argument("--output", required=True, type=Path)
    dispatch = commands.add_parser("dispatch")
    dispatch.add_argument("--tag", required=True)
    dispatch.add_argument("--github-output", required=True, type=Path)
    args = parser.parse_args()
    if args.command == "metadata":
        version_key(args.tag)
        release = gh_api(f"repos/{REPOSITORY}/releases/tags/{args.tag}")
        values = release_metadata(release, args.tag)
        args.release.write_text(json.dumps(release), encoding="utf-8")
        with args.github_output.open("a", encoding="utf-8") as output:
            for key, value in values.items():
                output.write(f"{key}={value}\n")
    elif args.command == "verify-installer":
        verify_installer(json.loads(args.release.read_text(encoding="utf-8")), args.installer)
    elif args.command == "dispatch":
        dispatch_channels(args.tag, args.github_output)
    else:
        version_key(args.tag)
        results = json.loads(os.environ["CHANNEL_RESULTS"])
        website_version = ""
        if results.get("website", {}).get("result") == "success":
            try:
                metadata = results.get("metadata", {}).get("outputs", {})
                website_version = verify_website(args.tag, metadata.get("notes_sha256", ""))
            except (OSError, ValueError) as error:
                print(f"::error::Website channel verification failed: {error}")
        result = channel_report(args.tag, results, website_version=website_version)
        run_id = os.environ.get("GITHUB_RUN_ID")
        if run_id:
            result["run_url"] = f"https://github.com/{REPOSITORY}/actions/runs/{run_id}"
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(json.dumps(result, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")
        markdown = report_markdown(result)
        args.output.with_suffix(".md").write_text(markdown, encoding="utf-8")
        with open(os.environ["GITHUB_STEP_SUMMARY"], "a", encoding="utf-8") as output:
            output.write(markdown)
        if not result["success"]:
            raise SystemExit(1)


if __name__ == "__main__":
    main()
