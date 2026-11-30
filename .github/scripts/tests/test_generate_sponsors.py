import html
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from html.parser import HTMLParser
from io import BytesIO, StringIO
from pathlib import Path
from string import Formatter
from urllib.error import HTTPError
from urllib.parse import urljoin, urlsplit
from unittest.mock import patch
from zipfile import ZipFile

SCRIPT_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPT_DIR))

import generate_sponsors as sponsors  # noqa: E402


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


class GenerateSponsorsTest(unittest.TestCase):
    def test_offline_sample_contains_the_same_four_pages_in_chapter_order(self):
        with ZipFile(sponsors.STATIC_SITE_FILES["downloads/spring-ticket.cbz"]) as archive:
            self.assertIsNone(archive.testzip())
            book = "春日车票/"
            self.assertEqual(json.loads(archive.read(book + "metadata.json"))["title"], "春日车票")
            self.assertTrue(archive.read(book + "cover.jpg").startswith(b"\xff\xd8"))
            pages = sorted(name for name in archive.namelist() if name.endswith(".webp"))
            self.assertEqual(pages, [f"{book}第 {chapter} 话/{page:02}.webp" for chapter in (1, 2) for page in (1, 2)])
            for index, name in enumerate(pages, 1):
                self.assertEqual(archive.read(name), sponsors.STATIC_SITE_FILES[f"assets/ticket-{index}.webp"].read_bytes())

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
            ["Higher featured", "Earlier featured"],
        )
        self.assertEqual(
            [item.name for item in sections.current],
            ["Earlier current", "Later current"],
        )
        self.assertEqual(
            [item.name for item in sections.historical],
            ["One-time supporter", "Historical monthly"],
        )

        public = json.loads(sponsors.render_public_json(sections))
        self.assertEqual(public["schemaVersion"], 2)
        self.assertEqual(public["sections"]["featured"][0]["name"], "Higher featured")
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

    def test_site_escapes_nicknames_and_keeps_love_sponsors_in_a_foldout(self) -> None:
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
        self.assertIn("<h2>置顶赞助</h2>", page)
        self.assertIn("<h2>当前赞助者</h2>", page)
        self.assertIn("<h2>历史赞助者</h2>", page)
        self.assertIn('👑 <a href="https://example.com"><strong>Featured Studio</strong></a>', page)
        self.assertIn("<strong>Past Supporter</strong>", page)
        love_section = page.split("<details>", 1)[1].split("</details>", 1)[0]
        self.assertIn("<summary>¥10/月爱心赞助（1）</summary>", love_section)
        self.assertIn("Love &lt;Supporter&gt;", love_section)
        self.assertNotIn("Love <Supporter>", page)

        readme = (
            "before\n"
            f"{sponsors.README_START}\n"
            "old content\n"
            f"{sponsors.README_END}\n"
            "after\n"
        )
        featured = sponsors.render_readme_featured(sections)
        featured_en = sponsors.render_readme_featured(sections, "Featured sponsors")
        first = sponsors.replace_marked_block(readme, featured)
        second = sponsors.replace_marked_block(first, featured)
        self.assertEqual(first, second)
        self.assertEqual(first.count("Featured Studio"), 1)
        self.assertIn("<sub>置顶赞助</sub>", featured)
        self.assertIn("<sub>Featured sponsors</sub>", featured_en)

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
            for path in paths:
                path.write_text(
                    "language navigation\n" + sponsors.README_START + "\n"
                    + sponsors.README_END + "\nproject description\n",
                    encoding="utf-8",
                )
            with patch.object(sponsors, "README_LABELS", paths):
                sections = sponsors.build_sections(source)
                outputs = sponsors.readme_updates(sections)
                self.assertEqual(
                    set(outputs),
                    {"README.md", "README.en.md", "README.de.md", "README.ja.md"},
                )
                for path, label in paths.items():
                    content = outputs[path.name]
                    self.assertIn(f"<sub>{label}</sub>", content)
                    self.assertIn("Featured Studio", content)
                    self.assertTrue(content.startswith("language navigation\n"))
                    self.assertTrue(content.endswith("project description\n"))
                    path.write_text(content, encoding="utf-8")
                self.assertEqual(sponsors.readme_updates(sections), {})
                for content in sponsors.readme_updates(sponsors.build_sections([])).values():
                    self.assertNotIn("Featured Studio", content)
                    self.assertIn(sponsors.README_START + "\n" + sponsors.README_END, content)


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
        files = {name: path.read_bytes() for name, path in sponsors.STATIC_SITE_FILES.items()}
        sections = self.sections(*records)
        for lang, (prefix, _) in sponsors.LANGUAGES.items():
            files[prefix + "index.html"] = sponsors.render_home_html(lang).encode()
            files[prefix + "sponsors/index.html"] = sponsors.render_sponsors_html(sections, lang).encode()
        files["sponsors.json"] = self.catalog(*records).encode()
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
            "index.html", "sponsors/index.html", "sponsors.json", "site.css", "home.js", "language.js",
            "zh-hant/index.html", "en/index.html", "de/index.html", "ja/index.html",
            "zh-hant/sponsors/index.html", "en/sponsors/index.html", "de/sponsors/index.html", "ja/sponsors/index.html",
            "assets/icon.svg", "assets/nemo-page.webp", "assets/reader-home.jpg", "assets/reader-tablet.webp",
            "assets/library-phone.webp", "assets/manga-spread.webp", "assets/spread-whole.webp",
            "assets/spread-split.webp", "assets/red-fuji.webp", "assets/great-wave.webp",
            "downloads/hokusai-sample.cbz",
            "sampler.js", "trial-reader.js", "sampler.css", "downloads/spring-ticket.cbz",
            "assets/ticket-1.webp", "assets/ticket-2.webp", "assets/ticket-3.webp", "assets/ticket-4.webp",
            "assets/ticket-cover.webp", "assets/ticket-library.webp", "assets/ticket-phone.webp", "assets/ticket-tablet.webp",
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

    def test_each_language_has_complete_static_home_sponsor_and_reader_copy(self):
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
                for document, suffix in [(home, ""), (ledger, "sponsors/")]:
                    self.assertIn(f'<html lang="{lang}">', document)
                    self.assertIn(f'rel="canonical" href="{sponsors.SITE_URL}{prefix}{suffix}"', document)
                    for tag in (*sponsors.LANGUAGES, "x-default"):
                        self.assertIn(f'rel="alternate" hreflang="{tag}"', document)
                self.assertIn(f'<h1 id="comic-title">{html.escape(local["ticket_title"])}</h1>', home)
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
                for n in range(1, 14):
                    self.assertIn(f'data-caption="{html.escape(local[f"panel_{n}"])}"', home)
                self.assertIn(f'data-next="{html.escape(local["next"])}"', home)
                self.assertIn(html.escape(local["love_title"].format(count=1)), ledger)
                self.assertIn("Love &lt;supporter&gt;", ledger)

    def test_approved_removal_refreshes_legacy_even_after_pages_was_updated(self):
        self.write_source()
        with self.mock_published(self.published_files()):
            self.prepare("--allow-removal")

        self.assertEqual((self.updates / "sponsors.json").read_text(encoding="utf-8"), self.catalog())
        outputs = self.github_output.read_text(encoding="utf-8")
        self.assertIn("site_changed=false", outputs)
        self.assertIn("repo_changed=true", outputs)


if __name__ == "__main__":
    unittest.main()
