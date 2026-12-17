import argparse
import json
import re
import os
from datetime import datetime
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from urllib.parse import urlsplit
from pathlib import Path


def is_project_release_url(url):
    parsed = urlsplit(url)
    return (
        parsed.scheme == "https"
        and parsed.netloc.lower() == "github.com"
        and parsed.path.lower().startswith("/cyrilpeng/venera-next/releases/")
    )


def clean_release_history(data):
    """Keep this app's distribution history separate from the original app."""
    for app in data.get("apps", []):
        if app.get("bundleIdentifier") != "com.github.cyrilpeng.veneranext":
            continue
        app["versions"] = [
            entry for entry in app.get("versions", [])
            if is_project_release_url(entry.get("downloadURL", ""))
        ]
    data["news"] = [
        entry for entry in data.get("news", [])
        if is_project_release_url(entry.get("url", ""))
    ]

def prepare_description(text):
    text = re.sub('<[^<]+?>', '', text) # Remove HTML tags
    text = re.sub(r'#{1,6}\s?', '', text) # Remove markdown header tags
    text = re.sub(r'\*{2}', '', text) # Remove all occurrences of two consecutive asterisks
    text = re.sub(r'(?<=\r|\n)-', '•', text) # Only replace - with • if it is preceded by \r or \n
    text = re.sub(r'`', '"', text) # Replace ` with "
    text = re.sub(r'\r\n\r\n', '\r \n', text) # Replace \r\n\r\n with \r \n (avoid incorrect display of the description regarding paragraphs)
    return text

def fetch_latest_release(repo_url, *, tag=None):
    if tag is not None and re.fullmatch(r"v\d+\.\d+\.\d+", tag) is None:
        raise ValueError("AltStore requires a stable release tag")
    endpoint = f"releases/tags/{tag}" if tag else "releases"
    api_url = f"https://api.github.com/repos/{repo_url}/{endpoint}"
    headers = {
        "Accept": "application/vnd.github+json",
        "X-GitHub-Api-Version": "2022-11-28",
    }
    token = os.environ.get("GITHUB_TOKEN") or os.environ.get("GH_TOKEN")
    if token:
        headers["Authorization"] = f"Bearer {token}"
    request = Request(api_url, headers=headers)
    try:
        with urlopen(request, timeout=30) as response:
            releases = json.load(response)
        if tag is not None:
            if (releases.get("tag_name") != tag or releases.get("draft") is not False
                    or releases.get("prerelease") is not False):
                raise RuntimeError("AltStore requires the matching published stable release")
            return releases
        for release in releases:
            if not release.get("draft") and not release.get("prerelease"):
                return release
        raise RuntimeError("No published release found.")
    except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as e:
        print(f"Error fetching releases: {e}")
        raise

def extract_version(tag_name):
    version_match = re.search(r"(\d+\.\d+\.\d+)", tag_name)
    if not version_match:
        raise RuntimeError(f"Could not parse version from tag_name: {tag_name}")
    return version_match.group(1)

def find_ipa_asset(assets, version):
    ipa_assets = [
        asset for asset in assets
        if asset.get("name", "").lower().endswith(".ipa")
    ]

    expected_name = re.compile(
        rf"^VeneraNext-ios-{re.escape(version)}(?:\+\d+)?\.ipa$",
        re.IGNORECASE,
    )
    for asset in ipa_assets:
        if expected_name.match(asset["name"]):
            return asset

    for asset in ipa_assets:
        name = asset["name"].lower()
        if name.startswith("veneranext-ios-") and version in name:
            return asset

    if len(ipa_assets) == 1:
        return ipa_assets[0]

    available = ", ".join(asset.get("name", "<unnamed>") for asset in assets)
    raise RuntimeError(
        "IPA file not found in release assets. "
        f"Available assets: {available or '<none>'}"
    )

def source_version(data):
    app = data["apps"][0]
    version = app.get("version", "")
    if not version and app.get("versions"):
        version = app["versions"][0].get("version", "")
    if isinstance(version, str) and re.fullmatch(r"\d+\.\d+\.\d+", version):
        return tuple(map(int, version.split(".")))
    return (0, 0, 0)


def update_json_file_release(json_file, latest_release, *, pending_source=None):
    if not isinstance(latest_release, dict):
        raise RuntimeError("Error getting latest release")

    try:
        with open(json_file, "r", encoding="utf-8-sig") as file:
            data = json.load(file)
    except json.JSONDecodeError as e:
        print(f"Error reading JSON file: {e}")
        data = {"apps": []}
        raise

    app = data["apps"][0]

    full_version = latest_release["tag_name"]
    tag = latest_release["tag_name"]
    version = extract_version(full_version)
    current_version = max(source_version(data), source_version(pending_source) if pending_source else (0, 0, 0))
    if current_version > tuple(map(int, version.split("."))):
        print("AltStore already contains a newer version.")
        return "superseded"
    version_date = latest_release["published_at"]
    date_obj = datetime.strptime(version_date, "%Y-%m-%dT%H:%M:%SZ")
    version_date = date_obj.strftime("%Y-%m-%d")

    description = latest_release.get("body") or ""
    description = prepare_description(description)

    assets = latest_release.get("assets", [])
    asset = find_ipa_asset(assets, version)
    download_url = asset["browser_download_url"]
    if not is_project_release_url(download_url):
        raise RuntimeError("IPA download URL must belong to VeneraNext releases")
    size = asset["size"]

    clean_release_history(data)

    version_entry = {
        "version": version,
        "date": version_date,
        "localizedDescription": description,
        "downloadURL": download_url,
        "size": size
    }

    app["versions"] = [
        item for item in app.setdefault("versions", [])
        if item.get("version") != version
    ]

    app["versions"].insert(0, version_entry)

    app.update({
        "version": version,
        "versionDate": version_date,
        "versionDescription": description,
        "downloadURL": download_url,
        "size": size
    })

    if "news" not in data:
        data["news"] = []

    news_identifier = f"release-{full_version}"
    date_string = date_obj.strftime("%d/%m/%y")
    news_entry = {
        "appID": "com.github.cyrilpeng.veneranext",
        "caption": f"Update of VeneraNext just got released!",
        "date": latest_release["published_at"],
        "identifier": news_identifier,
        "notify": True,
        "tintColor": "#0784FC",
        "title": f"{full_version} - VeneraNext  {date_string}",
        "url": f"https://github.com/CyrilPeng/venera-next/releases/tag/{tag}"
    }

    news_entry_exists = any(
        item.get("identifier") == news_identifier for item in data["news"]
    )
    if not news_entry_exists:
        data["news"].append(news_entry)

    try:
        with open(json_file, "w", encoding="utf-8") as file:
            json.dump(data, file, indent=2)
        print("JSON file updated successfully.")
        return "updated"
    except IOError as e:
        print(f"Error writing to JSON file: {e}")
        raise

def main():
    parser = argparse.ArgumentParser(description="Update the AltStore source from a published release")
    parser.add_argument("--tag")
    parser.add_argument("--github-output", type=Path)
    parser.add_argument("--pending-source", type=Path)
    parser.add_argument("--pending-url")
    args = parser.parse_args()
    repo_url = "CyrilPeng/venera-next"

    try:
        fetched_data_latest = fetch_latest_release(repo_url, tag=args.tag)
        json_file = "alt_store.json"
        pending_source = json.loads(args.pending_source.read_text(encoding="utf-8-sig")) if args.pending_source else None
        result = update_json_file_release(json_file, fetched_data_latest, pending_source=pending_source)
        if args.github_output is not None:
            state = "superseded" if result == "superseded" else "current"
            url = "https://raw.githubusercontent.com/CyrilPeng/Venera-Next/main/alt_store.json"
            current_source = json.loads(Path(json_file).read_text(encoding="utf-8-sig"))
            if pending_source and source_version(pending_source) > source_version(current_source):
                url = args.pending_url or url
            with args.github_output.open("a", encoding="utf-8") as output:
                output.write(f"state={state}\n")
                output.write(f"url={url}\n")
    except Exception as e:
        print(f"An error occurred: {e}")
        raise

if __name__ == "__main__":
    main()
