import html
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from datetime import datetime, timezone
from html.parser import HTMLParser
from io import BytesIO, StringIO
from pathlib import Path
from string import Formatter
from urllib.error import HTTPError
from urllib.parse import urljoin, urlsplit
from xml.etree import ElementTree
from unittest.mock import patch
from zipfile import ZipFile

SCRIPT_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPT_DIR))

import generate_sponsors as sponsors  # noqa: E402
import sponsor_identity_state as identities  # noqa: E402


class PageReferences(HTMLParser):
    def __init__(self):
        super().__init__()
        self.urls = []

    def handle_starttag(self, tag, attrs):
        self.urls.extend(value for name, value in attrs if name in {"href", "src", "data-src"} and value)


def _monthly(
    name: str,
    tier: int,
    started_at: str,
    *,
    status: str = "active",
    monthly_amount: int | None = None,
) -> dict:
    item = {
        "name": name,
        "tier": tier,
        "status": status,
        "kind": "monthly",
        "startedAt": started_at,
        "monthlyAmount": monthly_amount or tier,
    }
    if status == "historical":
        item["endedAt"] = "2026-06-01"
    return item


def _acknowledgement(
    name: str, account: str, started: str, *, acknowledgement="individual",
    emphasis="normal", placement="regular", status="active", kind="monthly",
) -> dict:
    return {
        "accountKey": identities.account_key(account, "test-identity"),
        "name": name, "acknowledgement": acknowledgement,
        "emphasis": emphasis, "placement": placement, "status": status, "kind": kind,
        "firstSupportedAt": int(datetime.fromisoformat(started).replace(tzinfo=timezone.utc).timestamp()),
    }


def _identity_account(record: dict) -> dict:
    return {"key": record["accountKey"], **{
        field: record[field] for field in (
            "name", "acknowledgement", "emphasis", "firstSupportedAt", "kind"
        )
    }}


def _display_payload(*records: dict, baseline=None, hidden=()) -> dict:
    hidden_accounts = [{**_identity_account(record), "name": None} for record in hidden]
    keys = [record["accountKey"] for record in hidden]
    state = identities.sign_state(
        [_identity_account(record) for record in records] + hidden_accounts,
        "test-identity", hidden_keys=keys,
    )
    return {
        "schemaVersion": 2, "sponsors": list(records),
        "identityState": state,
        "publishedIdentityState": identities.seal_state(state, "test-identity"),
        "baselineAccounts": None if baseline is None else [_identity_account(record) for record in baseline],
        "revokedAccountKeys": keys,
    }


class GenerateSponsorsTest(unittest.TestCase):
    def test_offline_sample_rebuilds_the_same_archive_from_site_pages(self):
        files = sponsors.build_static_site_files()
        sample = files["downloads/spring-ticket.cbz"]
        self.assertEqual(sponsors.build_static_site_files()["downloads/spring-ticket.cbz"], sample)
        with ZipFile(BytesIO(sample)) as archive:
            self.assertIsNone(archive.testzip())
            self.assertEqual({entry.date_time for entry in archive.infolist()}, {(2026, 11, 30, 0, 0, 0)})
            book = "春日车票/"
            metadata = json.loads(archive.read(book + "metadata.json"))
            self.assertEqual(metadata, {"title": "春日车票", "author": "VeneraNext", "tags": []})
            cover = (sponsors.SITE_SOURCE / "samples" / "spring-ticket-cover.jpg").read_bytes()
            self.assertTrue(cover.startswith(b"\xff\xd8"))
            self.assertEqual(archive.read(book + "cover.jpg"), cover)
            pages = [f"{book}第 {chapter} 话/{page:02}.webp" for chapter in (1, 2) for page in (1, 2)]
            self.assertEqual(archive.namelist(), [book + "metadata.json", book + "cover.jpg", *pages])
            for index, name in enumerate(pages, 1):
                self.assertEqual(archive.read(name), files[f"assets/ticket-{index}.webp"])

    def test_sections_follow_business_order(self) -> None:
        payload = {
            "schemaVersion": 1,
            "sponsors": [
                _monthly("Earlier featured", 200, "2025-01-01"),
                _monthly(
                    "Higher featured",
                    200,
                    "2026-01-01",
                    monthly_amount=300,
                ),
                _monthly("Later current", 80, "2026-02-01"),
                _monthly("Earlier current", 30, "2025-02-01"),
                _monthly("Current love", 10, "2026-02-01"),
                _monthly("Past love", 10, "2025-03-01", status="historical"),
                _monthly(
                    "Historical monthly",
                    80,
                    "2024-01-01",
                    status="historical",
                ),
                {
                    "name": "One-time supporter",
                    "tier": 30,
                    "status": "historical",
                    "kind": "oneTime",
                    "startedAt": "2023-01-01",
                },
            ],
        }

        sections = sponsors.build_sections(sponsors.parse_source(payload))

        self.assertEqual(
            [item.name for item in sections.featured],
            ["Earlier featured", "Higher featured"],
        )
        self.assertEqual(
            [item.name for item in sections.current],
            ["Earlier featured", "Higher featured", "Earlier current", "Later current"],
        )
        self.assertEqual(
            [item.name for item in sections.historical],
            ["One-time supporter", "Historical monthly"],
        )

        public = json.loads(sponsors.render_public_json(sections))
        self.assertEqual(public["schemaVersion"], 2)
        self.assertEqual(public["sections"]["featured"][0]["name"], "Earlier featured")
        self.assertEqual(
            public["sections"]["love"],
            [
                {"name": "Past love", "tier": 10, "kind": "monthly"},
                {"name": "Current love", "tier": 10, "kind": "monthly"},
            ],
        )
        legacy_sections = (
            public["sections"]["featured"]
            + public["sections"]["current"]
            + public["sections"]["historical"]
        )
        self.assertEqual(public["sponsors"], legacy_sections)
        self.assertEqual(len(legacy_sections), 6)
        self.assertTrue(all(item["tier"] in {30, 80, 200} for item in legacy_sections))

    def test_source_rejects_non_public_and_inconsistent_entries(self) -> None:
        invalid_payloads = [
            {
                "schemaVersion": 1,
                "sponsors": [_monthly("Unknown tier", 20, "2026-01-01")],
            },
            {
                "schemaVersion": 1,
                "sponsors": [
                    {
                        "name": "Active one-time",
                        "tier": 30,
                        "status": "active",
                        "kind": "oneTime",
                        "startedAt": "2026-01-01",
                    }
                ],
            },
            {
                "schemaVersion": 1,
                "sponsors": [
                    {
                        **_monthly("Non-featured promotion", 80, "2026-01-01"),
                        "url": "https://example.com",
                    }
                ],
            },
        ]

        for payload in invalid_payloads:
            with self.subTest(payload=payload):
                with self.assertRaises(ValueError):
                    sponsors.parse_source(payload)

    def test_site_escapes_nicknames_and_uses_secondary_collective_disclosure(self) -> None:
        payload = {
            "schemaVersion": 1,
            "sponsors": [
                {
                    **_monthly("Featured Studio", 200, "2026-01-01"),
                    "url": "https://example.com",
                    "image": "https://example.com/logo.png",
                    "imageAlt": "Featured Studio",
                },
                _monthly(
                    "Past Supporter",
                    80,
                    "2025-01-01",
                    status="historical",
                ),
                _monthly("Love <Supporter>", 10, "2025-01-01"),
            ],
        }
        sections = sponsors.build_sections(sponsors.parse_source(payload))

        page = sponsors.render_sponsors_html(sections)
        self.assertNotIn("置顶赞助", page)
        self.assertNotIn("<h2>当前</h2>", page)
        self.assertNotIn("<h2>历史</h2>", page)
        self.assertIn('class="sponsor-divider"', page)
        self.assertIn('href="https://ko-fi.com/cyrilpeng"', page)
        self.assertIn('<li><strong>Featured Studio</strong></li>', page)
        self.assertIn("<strong>Past Supporter</strong>", page)
        self.assertNotIn('role="tablist"', page)
        self.assertIn('<details id="collective-thanks" class="sponsor-collective">', page)
        self.assertIn('id="individual-title"', page)
        self.assertIn("集体鸣谢", page)
        self.assertIn("搜索全部昵称", page)
        self.assertIn("Love &lt;Supporter&gt;", page)
        self.assertIn('"Love \\u003cSupporter\\u003e"', page)
        self.assertNotIn("Love <Supporter>", page)
        self.assertNotIn("👑", page)
        self.assertNotIn("¥", page)
        self.assertNotIn("https://example.com", page)

        readme = (
            "before\n"
            f"{sponsors.README_START}\n"
            "old content\n"
            f"{sponsors.README_END}\n"
            "after\n"
        )
        featured = sponsors.render_readme_featured(sections)
        featured_en = sponsors.render_readme_featured(sections, "Individual thanks")
        first = sponsors.replace_marked_block(readme, featured)
        second = sponsors.replace_marked_block(first, featured)
        self.assertEqual(first, second)
        self.assertEqual(first.count("Featured Studio"), 1)
        self.assertIn("<sub>单独鸣谢</sub>", featured)
        self.assertIn("<sub>Individual thanks</sub>", featured_en)
        self.assertNotIn("👑", featured)
        self.assertNotIn("https://example.com", featured)

    def test_readme_updates_only_include_changed_promotions(self) -> None:
        source = sponsors.parse_source({
            "schemaVersion": 1,
            "sponsors": [_monthly("Featured Studio", 200, "2026-01-01")],
        })
        with tempfile.TemporaryDirectory() as directory:
            paths = {
                Path(directory) / path.name: label
                for path, label in sponsors.README_LABELS.items()
            }
            originals = {}
            for path in paths:
                readme = (sponsors.ROOT / path.name).read_text(encoding="utf-8")
                originals[path] = sponsors.replace_marked_block(readme, "")
                path.write_text(originals[path], encoding="utf-8")
            with patch.object(sponsors, "README_LABELS", paths):
                sections = sponsors.build_sections(source)
                outputs = sponsors.readme_updates(sections)
                self.assertEqual(
                    set(outputs),
                    {"README.md", "README.en.md", "README.de.md", "README.ja.md", "README.ko.md"},
                )
                for path, label in paths.items():
                    content = outputs[path.name]
                    self.assertIn(f"<sub>{label}</sub>", content)
                    self.assertIn("Featured Studio", content)
                    self.assertEqual(sponsors.replace_marked_block(content, ""), originals[path])
                    path.write_text(content, encoding="utf-8")
                self.assertEqual(sponsors.readme_updates(sections), {})
                for content in sponsors.readme_updates(sponsors.build_sections([])).values():
                    self.assertNotIn("Featured Studio", content)
                    self.assertIn(sponsors.README_START + "\n" + sponsors.README_END, content)

    def test_home_guides_and_readme_language_links_have_real_targets(self):
        readmes = {path.name: path.read_text(encoding="utf-8") for path in sponsors.README_LABELS}
        for name, content in readmes.items():
            navigation = PageReferences()
            navigation.feed(content.partition(sponsors.README_START)[0])
            self.assertEqual(
                {url for url in navigation.urls if url.startswith("README")},
                set(readmes) - {name}, name,
            )
        for lang in sponsors.LANGUAGES:
            with self.subTest(lang=lang):
                refs = PageReferences()
                refs.feed(sponsors.render_home_html(lang))
                name = "README.md" if lang.startswith("zh-") else f"README.{lang}.md"
                guides = [urlsplit(url) for url in refs.urls if "/blob/main/README" in url]
                self.assertTrue(guides)
                for guide in guides:
                    self.assertEqual(Path(guide.path).name, name)
                    self.assertIn(f'<a id="{guide.fragment}">', readmes[name])

    def test_readme_subtitle_links_lead_to_the_reader_sample_and_editor(self):
        editor = "tool/comic_subtitles/README.md"
        sample = "spec/comic-subtitles/fixtures/mountain-path-0.1.cbz"
        self.assertIn("## English quick start", (sponsors.ROOT / editor).read_text(encoding="utf-8"))
        self.assertTrue((sponsors.ROOT / sample).is_file())
        for path in sponsors.README_LABELS:
            with self.subTest(name=path.name):
                text = path.read_text(encoding="utf-8")
                english = path.name != "README.md"
                guide = f"doc/user/comic_subtitles.{'en' if english else 'zh'}.md"
                self.assertTrue((sponsors.ROOT / guide).is_file())
                self.assertIn('<a id="comic-subtitles">', text)
                self.assertIn("](#comic-subtitles)", text)
                self.assertIn(f"]({guide})", text)
                self.assertIn(f"]({editor}{'#english-quick-start' if english else ''})", text)
                self.assertIn(f"](https://raw.githubusercontent.com/CyrilPeng/Venera-Next/main/{sample})", text)

    def test_subtitle_preview_matches_the_downloadable_page_and_dialogue(self):
        files = sponsors.build_static_site_files()
        with ZipFile(BytesIO(files["downloads/mountain-path.cbz"])) as archive:
            page = ElementTree.fromstring(archive.read("book.acbf")).find("{*}body/{*}page")
            self.assertEqual(files["assets/mountain-path.png"], archive.read(page.find("{*}image").get("href")))
            lines = {layer.get("lang"): layer.findtext("{*}text-area/{*}p") for layer in page.findall("{*}text-layer")}
        for lang in sponsors.LANGUAGES:
            with self.subTest(lang=lang):
                home = sponsors.render_home_html(lang)
                for code in ("ja", "zh", "en"):
                    control = home.split(f'name="subtitle" value="{code}"', 1)[1].split(">", 1)[0]
                    self.assertIn(f'data-line="{html.escape(lines[code])}"', control)

    def test_new_feed_has_only_nicknames_and_display_attributes(self):
        records = [
            _acknowledgement("Earlier regular", "ordinary", "2024-01-01"),
            _acknowledgement("Later pinned", "pinned-b", "2026-01-01", emphasis="bold", placement="pinned"),
            _acknowledgement("Earlier pinned", "pinned-a", "2025-01-01", emphasis="bold", placement="pinned"),
            _acknowledgement("Past bold", "past", "2023-01-01", emphasis="bold", status="historical"),
            _acknowledgement("Small one-time", "small", "2022-01-01", acknowledgement="collective", status="historical", kind="oneTime"),
        ]
        sections = sponsors.build_sections(sponsors.parse_source(_display_payload(*records)))
        new = json.loads(sponsors.render_display_json(sections))
        self.assertEqual(new["schemaVersion"], 3)
        self.assertEqual(set(new["sections"]), {"current", "historical", "collective"})
        self.assertEqual([record["name"] for record in new["sections"]["current"]],
                         ["Earlier pinned", "Later pinned", "Earlier regular"])
        for section in new["sections"].values():
            for record in section:
                self.assertEqual(set(record), {"name", "emphasis", "placement"})
        old = json.loads(sponsors.render_public_json(sections))
        self.assertEqual(old["sections"]["love"], [{"name": "Small one-time", "tier": 10, "kind": "oneTime"}])
        self.assertTrue(all(record["tier"] in {30, 80, 200} for record in old["sponsors"]))
        self.assertNotIn("Small one-time", [record["name"] for record in old["sponsors"]])

    def test_new_source_rejects_duplicate_ids_and_invalid_pinning(self):
        record = _acknowledgement("Name", "account", "2026-01-01")
        invalid = [
            {"schemaVersion": 2, "sponsors": [record, record]},
            _display_payload({**record, "placement": "pinned"}),
            _display_payload({**record, "placement": "pinned", "emphasis": "bold", "status": "historical"}),
            {"schemaVersion": 2, "sponsors": [{**record, "tier": 80}]},
        ]
        for payload in invalid:
            with self.subTest(payload=payload), self.assertRaises(ValueError):
                sponsors.parse_source(payload)

    def test_collective_json_cannot_break_out_of_its_script_element(self):
        name = '</script><img src=x onerror="alert(1)">'
        record = _monthly(name, 10, "2026-01-01")
        page = sponsors.render_sponsors_html(sponsors.build_sections(sponsors.parse_source({"schemaVersion": 1, "sponsors": [record]})))
        self.assertNotIn(name, page)
        self.assertIn('\\u003c/script\\u003e', page)
        self.assertIn(html.escape(name), page)


class PrepareSponsorPagesTest(unittest.TestCase):
    def setUp(self) -> None:
        self.directory = Path(self.enterContext(tempfile.TemporaryDirectory()))
        self.source = self.directory / "source.json"
        self.site = self.directory / "site"
        self.updates = self.directory / "updates"
        self.github_output = self.directory / "github-output"
        self.legacy = self.directory / "sponsors.json"
        self.enterContext(patch.object(sponsors, "LEGACY_PATH", self.legacy))
        self.enterContext(patch.object(sponsors, "README_LABELS", {}))
        self.enterContext(patch.dict(sponsors.os.environ, {"AFDIAN_IDENTITY_SECRET": "test-identity"}))
        self.enterContext(redirect_stdout(StringIO()))
        self.record = _monthly("Love supporter", 10, "2026-01-01")
        self.legacy.write_text(self.catalog(self.record), encoding="utf-8")
        self.write_source(self.record)

    def sections(self, *records):
        return sponsors.build_sections(sponsors.parse_source(self.payload(*records)))

    def payload(self, *records):
        return {"schemaVersion": 1, "sponsors": list(records)}

    def catalog(self, *records):
        return sponsors.render_public_json(self.sections(*records))

    def published_files(self, *records):
        files = sponsors.build_static_site_files()
        sections = self.sections(*records)
        for lang, (prefix, _) in sponsors.LANGUAGES.items():
            files[prefix + "index.html"] = sponsors.render_home_html(lang).encode()
            files[prefix + "sponsors/index.html"] = sponsors.render_sponsors_html(sections, lang).encode()
            for slug in ("privacy", "code-signing"):
                files[f"{prefix}{slug}/index.html"] = sponsors.render_policy_html(lang, slug).encode()
        files["sponsors.json"] = self.catalog(*records).encode()
        files["sponsors-v3.json"] = sponsors.render_display_json(sections).encode()
        files["sponsors-v4.json"] = (json.dumps(sponsors._legacy_display_catalog(sections), ensure_ascii=False, indent=2) + "\n").encode()
        return files

    def mock_published(self, files):
        def read(name, *, allow_missing=False):
            return files.get(name) if allow_missing else files[name]
        return patch.object(sponsors, "_read_published_file", side_effect=read)

    def write_source(self, *records):
        self.source.write_text(json.dumps(self.payload(*records)), encoding="utf-8")

    def prepare(self, *flags):
        sponsors.main([
            "--source", str(self.source),
            "--site-dir", str(self.site),
            "--repo-updates-dir", str(self.updates),
            "--github-output", str(self.github_output),
            *flags,
        ])

    def test_initial_deploy_requires_an_explicit_bootstrap_when_pages_is_missing(self):
        with BytesIO() as response, patch.object(sponsors, "urlopen", side_effect=HTTPError(
            sponsors.SITE_URL, 404, "missing", None, response,
        )):
            with self.assertRaises(HTTPError):
                self.prepare()
            self.prepare("--bootstrap-pages")

        files = {path.relative_to(self.site).as_posix() for path in self.site.rglob("*") if path.is_file()}
        self.assertEqual(files, {
            "index.html", "sponsors/index.html", "sponsors.json", "sponsors-v3.json", "sponsors-v4.json", "site.css", "home.js", "language.js", "sponsors.js",
            "zh-hant/index.html", "en/index.html", "de/index.html", "ja/index.html", "ko/index.html",
            "zh-hant/sponsors/index.html", "en/sponsors/index.html", "de/sponsors/index.html", "ja/sponsors/index.html", "ko/sponsors/index.html",
            *(f"{prefix}{page}/index.html" for prefix in ("", "zh-hant/", "en/", "de/", "ja/", "ko/")
              for page in ("privacy", "code-signing")),
            "assets/icon.svg",
            "sampler.js", "trial-reader.js", "sampler.css", "downloads/spring-ticket.cbz",
            "assets/mountain-path.png", "downloads/mountain-path.cbz",
            "assets/ticket-1.webp", "assets/ticket-2.webp", "assets/ticket-3.webp", "assets/ticket-4.webp",
            "assets/ticket-cover.webp", "assets/ticket-library.webp", "assets/ticket-phone.webp", "assets/ticket-tablet.webp",
            "assets/demo-1.webp", "assets/demo-2.webp", "assets/demo-3.webp", "assets/demo-4.webp",
        })
        home = (self.site / "index.html").read_text(encoding="utf-8")
        self.assertIn('href="sponsors/"', home)
        self.assertIn("/releases/latest", home)
        self.assertNotIn(self.record["name"], home)
        sponsor_page = (self.site / "sponsors/index.html").read_text(encoding="utf-8")
        self.assertIn('href="../"', sponsor_page)
        self.assertIn(self.record["name"], sponsor_page)
        self.assertIn("site_changed=true", self.github_output.read_text(encoding="utf-8"))
        self.assertFalse(self.updates.exists())

    def test_duplicate_love_names_are_protected_by_the_published_baseline(self):
        previous = self.catalog(self.record, self.record)
        with self.mock_published({"sponsors.json": previous.encode()}):
            with self.assertRaisesRegex(ValueError, "remove or replace 1"):
                self.prepare("--bootstrap-pages")
            self.assertFalse(self.site.exists())

            preview = self.directory / "previous.json"
            self.prepare("--preview-baseline", str(preview))
            self.assertEqual(preview.read_text(encoding="utf-8"), previous)

    def test_identical_pages_and_new_sponsors_do_not_cause_repo_updates(self):
        current = _monthly("New supporter", 30, "2026-01-02")
        self.write_source(self.record, current)
        results = [
            (self.published_files(self.record), "site_changed=true"),
            (self.published_files(self.record, current), "site_changed=false"),
        ]
        for published, expected in results:
            with self.subTest(expected=expected), self.mock_published(published):
                self.github_output.unlink(missing_ok=True)
                self.prepare()
                self.assertIn(expected, self.github_output.read_text(encoding="utf-8"))
                self.assertFalse(self.updates.exists())

    def test_pages_ship_local_assets_and_links_under_the_project_url(self):
        with self.mock_published(self.published_files(self.record)):
            self.prepare()
        site_url = urlsplit(sponsors.SITE_URL)
        for path in self.site.rglob("index.html"):
            page = path.relative_to(self.site).as_posix()
            references = PageReferences()
            references.feed((self.site / page).read_text(encoding="utf-8"))
            for link in references.urls:
                target = urlsplit(urljoin(sponsors.SITE_URL + page, link))
                if target.netloc != site_url.netloc:
                    continue
                with self.subTest(page=page, link=link):
                    self.assertTrue(target.path.startswith(site_url.path))
                    name = target.path.removeprefix(site_url.path)
                    if target.path.endswith("/"):
                        name += "index.html"
                    self.assertTrue((self.site / name).is_file())

    def test_pages_publish_html_and_asset_changes_without_a_catalog_change(self):
        baseline = self.published_files(self.record)
        for name in baseline.keys() - {"sponsors.json"}:
            for previous in (None, b"outdated"):
                files = baseline.copy()
                if previous is None:
                    del files[name]
                else:
                    files[name] = previous
                with self.subTest(name=name, previous=previous), self.mock_published(files):
                    self.github_output.unlink(missing_ok=True)
                    self.prepare()
                    outputs = self.github_output.read_text(encoding="utf-8")
                    self.assertIn("site_changed=true", outputs)
                    self.assertIn("repo_changed=false", outputs)

    def test_each_language_has_complete_static_site_copy(self):
        def messages(lang):
            return json.loads((sponsors.SITE_SOURCE / "locales" / f"{lang}.json").read_bytes())

        def fields(value):
            return sorted(name for _, name, _, _ in Formatter().parse(value) if name)

        reference = messages("zh-Hans")
        sections = self.sections(_monthly("Love <supporter>", 10, "2026-01-01"))
        for lang, (prefix, _) in sponsors.LANGUAGES.items():
            with self.subTest(lang=lang):
                local = messages(lang)
                self.assertEqual(local.keys(), reference.keys())
                for key, value in local.items():
                    self.assertTrue(value.strip(), key)
                    self.assertEqual(fields(value), fields(reference[key]), key)
                home = sponsors.render_home_html(lang)
                ledger = sponsors.render_sponsors_html(sections, lang)
                privacy = sponsors.render_policy_html(lang, "privacy")
                signing = sponsors.render_policy_html(lang, "code-signing")
                for document, suffix in [(home, ""), (ledger, "sponsors/"),
                                         (privacy, "privacy/"), (signing, "code-signing/")]:
                    self.assertIn(f'<html lang="{lang}">', document)
                    self.assertIn(f'rel="canonical" href="{sponsors.SITE_URL}{prefix}{suffix}"', document)
                    for tag in (*sponsors.LANGUAGES, "x-default"):
                        self.assertIn(f'rel="alternate" hreflang="{tag}"', document)
                    footer = document.split("<footer", 1)[1]
                    parent = "../" if suffix else ""
                    for slug in ("privacy", "code-signing"):
                        self.assertIn(f'href="{parent}{slug}/"', footer)
                for document, slug in [(privacy, "privacy"), (signing, "code-signing")]:
                    self.assertIn('<h1>' + html.escape(local[slug.replace("-", "_")]) + '</h1>', document)
                    self.assertIn('href="../sponsors/"', document)
                    self.assertNotIn('href="../sponsors/" aria-current="page"', document)
                    page_url = f"{sponsors.SITE_URL}{prefix}{slug}/"
                    picker = PageReferences()
                    picker.feed(document.split('<details class="language-picker">', 1)[1].split('</details>', 1)[0])
                    self.assertEqual(
                        {urljoin(page_url, href) for href in picker.urls if not href.startswith("#")},
                        {f"{sponsors.SITE_URL}{path}{slug}/" + ("?lang=zh-Hans" if not path and prefix else "")
                         for path, _ in sponsors.LANGUAGES.values()},
                    )
                self.assertIn('href="code-signing/"', home.split('<footer', 1)[0])
                self.assertIn('href="../privacy/"', signing.split('<footer', 1)[0])
                self.assertIn(f'<h1 id="hero-title">{html.escape(local["hero_title"])}</h1>', home)
                reader = home.split('<dialog id="trial-reader"', 1)[1].split('</dialog>', 1)[0]
                self.assertEqual(reader.count('class="trial-page"'), 4)
                self.assertEqual(home.count('class="trial-page"'), 4)
                for message in ("chapter_boundary", "compare_modes", "release_next", "release_previous"):
                    self.assertIn(html.escape(local[message]), reader)
                for direction in ("next", "previous"):
                    hint = html.escape(local[f"hint_continuous_{direction}"])
                    self.assertIn(f'data-direction="{direction}" data-hint="{hint}"', reader)
                for action in ("next_page", "prev_page"):
                    self.assertIn(f'<span class="gallery-label">{html.escape(local[action])}</span>', home)
                for key in ("individual_title", "collective_title", "search_nickname"):
                    self.assertIn(html.escape(local[key]), ledger)
                self.assertIn("Love &lt;supporter&gt;", ledger)

    def test_approved_removal_refreshes_legacy_even_after_pages_was_updated(self):
        self.write_source()
        with self.mock_published(self.published_files()):
            self.prepare("--allow-removal")

        self.assertEqual((self.updates / "sponsors.json").read_text(encoding="utf-8"), self.catalog())
        outputs = self.github_output.read_text(encoding="utf-8")
        self.assertIn("site_changed=false", outputs)
        self.assertIn("repo_changed=true", outputs)

    def test_same_account_rename_does_not_require_removal_permission(self):
        previous = _acknowledgement("Old nickname", "account", "2026-01-01")
        current = {**previous, "name": "New nickname"}
        old_catalog = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(_display_payload(previous))))
        self.legacy.write_text(old_catalog, encoding="utf-8")
        self.source.write_text(json.dumps(_display_payload(current, baseline=[previous])), encoding="utf-8")
        with self.mock_published({"sponsors.json": old_catalog.encode()}):
            self.prepare()
        new = json.loads((self.site / "sponsors-v3.json").read_text(encoding="utf-8"))
        self.assertEqual(new["sections"]["current"][0]["name"], "New nickname")
        self.assertFalse(self.updates.exists())

    def test_missing_one_of_two_same_named_accounts_still_stops_publication(self):
        first = _acknowledgement("Same nickname", "first", "2026-01-01")
        second = _acknowledgement("Same nickname", "second", "2026-01-01")
        old = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(_display_payload(first, second))))
        self.legacy.write_text(old, encoding="utf-8")
        self.source.write_text(json.dumps(_display_payload(first, baseline=[first, second])), encoding="utf-8")
        with self.mock_published({"sponsors.json": old.encode()}):
            with self.assertRaisesRegex(ValueError, "remove or replace 1"):
                self.prepare()
        self.assertFalse(self.site.exists())

    def test_confirmed_opt_out_updates_both_feeds_and_removes_name_from_state(self):
        previous = _acknowledgement("Withdrawn name", "account", "2026-01-01", emphasis="bold")
        old = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(_display_payload(previous))))
        self.legacy.write_text(old, encoding="utf-8")
        self.source.write_text(json.dumps(_display_payload(baseline=[previous], hidden=[previous])), encoding="utf-8")
        with self.mock_published({"sponsors.json": old.encode()}):
            self.prepare()
        for name in ("sponsors.json", "sponsors-v3.json", identities.STATE_FILENAME):
            self.assertNotIn("Withdrawn name", (self.site / name).read_text(encoding="utf-8"))
        self.assertTrue((self.updates / "sponsors.json").exists())
        state = json.loads((self.site / identities.STATE_FILENAME).read_text(encoding="utf-8"))
        self.assertEqual(identities.open_state(state, "test-identity")["accounts"][0]["emphasis"], "bold")

    def test_linked_kofi_opt_out_applies_to_all_public_views_and_repeated_baselines(self):
        record = _acknowledgement("Linked withdrawn name", "linked", "2026-01-01",
                                  emphasis="bold", placement="pinned")
        source = _display_payload(record, baseline=[record])
        old_sections = sponsors.build_sections(sponsors.parse_source(source))
        old = sponsors.render_public_json(old_sections)
        self.legacy.write_text(old, encoding="utf-8")
        self.source.write_text(json.dumps(source), encoding="utf-8")
        readme = self.directory / "README.md"
        readme.write_text(sponsors.replace_marked_block(
            f"{sponsors.README_START}\n{sponsors.README_END}",
            sponsors.render_readme_featured(old_sections),
        ), encoding="utf-8")
        hidden = {
            "schemaVersion": 1, "updatedAt": "2026-10-02T00:00:00Z", "sponsors": [{
                "id": "manual-linked", "afdianUserId": "linked", "name": None, "visible": False,
                "acknowledgement": "individual", "emphasis": "normal",
                "firstSupportedAt": "2026-10-01T00:00:00Z", "lastSupportedAt": "2026-10-01T00:00:00Z",
                "totalPaidCny": "80", "highestMonthlyTierCny": "0",
            }],
        }
        with patch.object(sponsors, "README_LABELS", {readme: "单独鸣谢"}), patch.dict(
            sponsors.os.environ, {"KOFI_SPONSORS_JSON": json.dumps(hidden)},
        ):
            with self.mock_published({"sponsors.json": old.encode()}):
                self.prepare()
            for filename in ("sponsors.json", "sponsors-v3.json", "sponsors-v4.json", "sponsors/index.html"):
                self.assertNotIn(record["name"], (self.site / filename).read_text(encoding="utf-8"))
            self.assertNotIn(record["name"], (self.updates / "README.md").read_text(encoding="utf-8"))
            self.assertNotIn(record["name"], (self.updates / "sponsors.json").read_text(encoding="utf-8"))
            # Afdian's encrypted source retains its own visibility; only the
            # merged state controls public views for a linked Ko-fi withdrawal.
            original = json.loads((self.site / identities.STATE_FILENAME).read_bytes())
            self.assertEqual(identities.open_state(original, "test-identity")["accounts"][0]["name"], record["name"])
            previous_files = {path.relative_to(self.site).as_posix(): path.read_bytes()
                              for path in self.site.rglob("*") if path.is_file()}
            self.legacy.write_bytes((self.updates / "sponsors.json").read_bytes())
            readme.write_bytes((self.updates / "README.md").read_bytes())
            self.github_output.unlink()
            with self.mock_published(previous_files):
                self.prepare()
            self.assertIn("site_changed=false", self.github_output.read_text(encoding="utf-8"))
            self.assertIn("repo_changed=false", self.github_output.read_text(encoding="utf-8"))
            hidden["sponsors"][0].update(name="Restored nickname", visible=True, restoreVisibility=True)
            with patch.dict(sponsors.os.environ, {"KOFI_SPONSORS_JSON": json.dumps(hidden)}), self.mock_published(previous_files):
                self.prepare()
            for filename in ("sponsors.json", "sponsors-v3.json", "sponsors-v4.json"):
                self.assertIn("nickname" if filename == "sponsors-v4.json" else record["name"],
                              (self.site / filename).read_text(encoding="utf-8"))

    def test_identical_account_state_does_not_create_daily_deployments_or_commits(self):
        record = _acknowledgement("Name", "account", "2026-01-01")
        source = _display_payload(record)
        old = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(source)))
        self.legacy.write_text(old, encoding="utf-8")
        self.source.write_text(json.dumps(source), encoding="utf-8")
        with self.mock_published({"sponsors.json": old.encode()}):
            self.prepare()
        previous_files = {path.relative_to(self.site).as_posix(): path.read_bytes()
                          for path in self.site.rglob("*") if path.is_file()}
        source["baselineAccounts"] = source["identityState"]["accounts"]
        self.source.write_text(json.dumps(source), encoding="utf-8")
        self.github_output.unlink()
        with self.mock_published(previous_files):
            self.prepare()
        self.assertIn("site_changed=false", self.github_output.read_text(encoding="utf-8"))
        self.assertIn("repo_changed=false", self.github_output.read_text(encoding="utf-8"))
        self.assertFalse(self.updates.exists())

    def test_plaintext_identity_history_cannot_be_published(self):
        record = _acknowledgement("Name", "account", "2026-01-01")
        source = _display_payload(record)
        source["publishedIdentityState"] = source["identityState"]
        old = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(source)))
        self.legacy.write_text(old, encoding="utf-8")
        self.source.write_text(json.dumps(source), encoding="utf-8")
        with self.mock_published({"sponsors.json": old.encode()}):
            with self.assertRaisesRegex(ValueError, "Invalid encrypted"):
                self.prepare()
        self.assertFalse(self.site.exists())

    def test_old_snapshot_aliases_do_not_block_id_verified_compatibility_refresh(self):
        previous = _acknowledgement("Recent nickname", "account", "2026-01-01")
        current = {**previous, "name": "Newest nickname"}
        legacy = {**previous, "name": "Much older nickname"}
        old_snapshot = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(_display_payload(legacy))))
        self.legacy.write_text(old_snapshot, encoding="utf-8")
        previous_catalog = sponsors.render_public_json(sponsors.build_sections(sponsors.parse_source(_display_payload(previous))))
        self.source.write_text(json.dumps(_display_payload(current, baseline=[previous])), encoding="utf-8")
        with self.mock_published({"sponsors.json": previous_catalog.encode()}):
            self.prepare("--refresh-compatibility")
        snapshot = json.loads((self.updates / "sponsors.json").read_text(encoding="utf-8"))
        self.assertEqual(snapshot["sections"]["current"][0]["name"], "Newest nickname")


if __name__ == "__main__":
    unittest.main()
