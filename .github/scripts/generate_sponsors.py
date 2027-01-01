"""Build the site, an amount-free acknowledgement feed, and a legacy feed.

The synchronization script owns payment classification and lifetime rights.
Version 2 source records contain signed identities and payment statistics. The
merged version 4 feed uses recent payment order and cumulative presentation
rights. Old apps keep reading the amount-free v3 and strict-tier legacy feeds;
version 1 source input is accepted for migration and offline fixtures.
"""

from __future__ import annotations

import argparse
import html
import json
import os
import posixpath
import time
from collections import Counter
from dataclasses import dataclass
from datetime import date, datetime, timezone
from io import BytesIO
from pathlib import Path
from string import Template
from urllib.error import HTTPError
from urllib.parse import urlparse
from urllib.request import Request, urlopen
from zipfile import ZipFile, ZipInfo

from sponsor_identity_state import STATE_FILENAME, open_state, validate_accounts, validate_keys
from sponsor_acknowledgements import (
    STATE_FILENAME as ACKNOWLEDGEMENT_STATE_FILENAME,
    build_acknowledgements,
    hidden_identity_keys,
    open_acknowledgement_state,
    render_acknowledgement_catalog,
    verify_recent_contributions,
)

ROOT = Path(__file__).resolve().parents[2]
SITE_URL = "https://cyrilpeng.github.io/Venera-Next/"
LEGACY_PATH = ROOT / "sponsors.json"
SITE_SOURCE = ROOT / "site"
LANGUAGES = {
    "zh-Hans": ("", "简体中文"),
    "zh-Hant": ("zh-hant/", "繁體中文"),
    "en": ("en/", "English"),
    "de": ("de/", "Deutsch"),
    "ja": ("ja/", "日本語"),
    "ko": ("ko/", "한국어"),
}
STATIC_SITE_FILES = {
    name: SITE_SOURCE / name
    for name in (
        "site.css",
        "home.js",
        "language.js",
        "sponsors.js",
        "sampler.js",
        "trial-reader.js",
        "sampler.css",
        "assets/ticket-1.webp",
        "assets/ticket-2.webp",
        "assets/ticket-3.webp",
        "assets/ticket-4.webp",
        "assets/ticket-cover.webp",
        "assets/ticket-library.webp",
        "assets/ticket-phone.webp",
        "assets/ticket-tablet.webp",
        "assets/demo-1.webp",
        "assets/demo-2.webp",
        "assets/demo-3.webp",
        "assets/demo-4.webp",
    )
} | {"assets/icon.svg": ROOT / "assets" / "Venera-Next.svg"}
README_LABELS = {
    ROOT / "README.md": "单独鸣谢",
    ROOT / "README.en.md": "Individual thanks",
    ROOT / "README.de.md": "Individueller Dank",
    ROOT / "README.ja.md": "個別の謝辞",
    ROOT / "README.ko.md": "개별 감사",
}

README_START = "<!-- featured-sponsors:start -->"
README_END = "<!-- featured-sponsors:end -->"

LOVE_TIER = 10
VALID_TIERS = {LOVE_TIER, 30, 80, 200}
VALID_STATUSES = {"active", "historical"}
VALID_KINDS = {"monthly", "oneTime"}
SECTION_TIERS = {
    "featured": {200},
    "current": {30, 80},
    "love": {LOVE_TIER},
    "historical": {30, 80, 200},
}
ALLOWED_FIELDS = {
    "name",
    "tier",
    "status",
    "kind",
    "startedAt",
    "endedAt",
    "monthlyAmount",
    "url",
    "image",
    "imageAlt",
}
DISPLAY_SOURCE_FIELDS = {
    "accountKey", "name", "acknowledgement", "emphasis", "placement",
    "status", "kind", "firstSupportedAt",
}


@dataclass(frozen=True)
class Sponsor:
    name: str
    tier: int
    status: str
    kind: str
    started_at: date
    ended_at: date | None
    monthly_amount: int | None
    url: str | None
    image: str | None
    image_alt: str | None
    source_index: int
    acknowledgement: str
    emphasis: str
    placement: str
    account_key: str | None = None
    first_supported_at: int | None = None


@dataclass(frozen=True)
class SponsorSections:
    current: tuple[Sponsor, ...]
    collective: tuple[Sponsor, ...]
    historical: tuple[Sponsor, ...]

    @property
    def featured(self) -> tuple[Sponsor, ...]:
        return tuple(sponsor for sponsor in self.current if sponsor.placement == "pinned")

    @property
    def love(self) -> tuple[Sponsor, ...]:
        return self.collective


def _read_text(path: Path) -> str:
    return path.read_bytes().decode("utf-8-sig").replace("\r\n", "\n")


def _required_string(raw: dict, field: str, index: int) -> str:
    value = raw.get(field)
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"sponsors[{index}].{field} must be a non-empty string")
    return value.strip()


def _optional_string(raw: dict, field: str, index: int) -> str | None:
    value = raw.get(field)
    if value is None:
        return None
    if not isinstance(value, str) or not value.strip():
        raise ValueError(f"sponsors[{index}].{field} must be null or a non-empty string")
    return value.strip()


def _parse_date(value: str | None, field: str, index: int) -> date | None:
    if value is None:
        return None
    try:
        return date.fromisoformat(value)
    except ValueError as error:
        raise ValueError(
            f"sponsors[{index}].{field} must use YYYY-MM-DD format"
        ) from error


def _validate_https_url(value: str | None, field: str, index: int) -> None:
    if value is None:
        return
    parsed = urlparse(value)
    if parsed.scheme != "https" or not parsed.netloc:
        raise ValueError(f"sponsors[{index}].{field} must be an HTTPS URL")


def _validate_image(value: str | None, index: int) -> None:
    if value is None:
        return
    if value.startswith("assets/") and ".." not in Path(value).parts:
        return
    _validate_https_url(value, "image", index)


def parse_source(payload: object) -> list[Sponsor]:
    if not isinstance(payload, dict):
        raise ValueError("sponsor source must be a JSON object")
    if payload.get("schemaVersion") == 2:
        return _parse_display_source(payload.get("sponsors"))
    if payload.get("schemaVersion") != 1:
        raise ValueError("sponsor source schemaVersion must be 1 or 2")
    raw_sponsors = payload.get("sponsors")
    if not isinstance(raw_sponsors, list):
        raise ValueError("sponsor source sponsors must be a list")

    sponsors: list[Sponsor] = []
    for index, raw in enumerate(raw_sponsors):
        if not isinstance(raw, dict):
            raise ValueError(f"sponsors[{index}] must be an object")
        unknown_fields = set(raw) - ALLOWED_FIELDS
        if unknown_fields:
            unknown = ", ".join(sorted(unknown_fields))
            raise ValueError(f"sponsors[{index}] has unknown fields: {unknown}")

        name = _required_string(raw, "name", index)
        if "\n" in name or "\r" in name:
            raise ValueError(f"sponsors[{index}].name must be a single line")

        tier = raw.get("tier")
        if type(tier) is not int or tier not in VALID_TIERS:
            raise ValueError(f"sponsors[{index}].tier must be 10, 30, 80, or 200")
        status = _required_string(raw, "status", index)
        if status not in VALID_STATUSES:
            raise ValueError(f"sponsors[{index}].status must be active or historical")
        kind = _required_string(raw, "kind", index)
        if kind not in VALID_KINDS:
            raise ValueError(f"sponsors[{index}].kind must be monthly or oneTime")

        started_at = _parse_date(
            _required_string(raw, "startedAt", index), "startedAt", index
        )
        ended_at = _parse_date(_optional_string(raw, "endedAt", index), "endedAt", index)
        monthly_amount = raw.get("monthlyAmount")
        url = _optional_string(raw, "url", index)
        image = _optional_string(raw, "image", index)
        image_alt = _optional_string(raw, "imageAlt", index)

        if kind == "monthly":
            if type(monthly_amount) is not int or monthly_amount < tier:
                raise ValueError(
                    f"sponsors[{index}].monthlyAmount must be an integer no lower than tier"
                )
            if status == "active" and ended_at is not None:
                raise ValueError(f"sponsors[{index}] is active and cannot have endedAt")
            if status == "historical" and tier != LOVE_TIER and ended_at is None:
                raise ValueError(
                    f"sponsors[{index}] is historical monthly and requires endedAt"
                )
        else:
            if status != "historical":
                raise ValueError(f"sponsors[{index}] oneTime sponsors must be historical")
            if tier != 30:
                raise ValueError(f"sponsors[{index}] oneTime sponsors use tier 30")
            if monthly_amount is not None or ended_at is not None:
                raise ValueError(
                    f"sponsors[{index}] oneTime sponsors cannot have monthlyAmount or endedAt"
                )

        if ended_at is not None and started_at is not None and ended_at < started_at:
            raise ValueError(f"sponsors[{index}].endedAt cannot precede startedAt")

        is_featured = kind == "monthly" and status == "active" and tier == 200
        if not is_featured and any((url, image, image_alt)):
            raise ValueError(
                f"sponsors[{index}] promotion fields are reserved for active tier-200 sponsors"
            )
        if image_alt is not None and image is None:
            raise ValueError(f"sponsors[{index}].imageAlt requires image")
        _validate_https_url(url, "url", index)
        _validate_image(image, index)

        sponsors.append(
            Sponsor(
                name=name,
                tier=tier,
                status=status,
                kind=kind,
                started_at=started_at,
                ended_at=ended_at,
                monthly_amount=monthly_amount,
                url=url,
                image=image,
                image_alt=image_alt,
                source_index=index,
                acknowledgement="collective" if tier == LOVE_TIER else "individual",
                emphasis="bold" if kind == "monthly" and tier >= 80 else "normal",
                placement="pinned" if is_featured else "regular",
            )
        )
    return sponsors


def _parse_display_source(raw_sponsors: object) -> list[Sponsor]:
    if not isinstance(raw_sponsors, list):
        raise ValueError("sponsor source sponsors must be a list")
    accounts = []
    sponsors = []
    for index, raw in enumerate(raw_sponsors):
        if not isinstance(raw, dict) or set(raw) != DISPLAY_SOURCE_FIELDS:
            raise ValueError(f"sponsors[{index}] has invalid display source fields")
        _required_string(raw, "name", index)
        accounts.append({"key": raw["accountKey"], **{
            field: raw[field] for field in (
                "name", "acknowledgement", "emphasis", "firstSupportedAt", "kind"
            )
        }})
        if raw["status"] not in VALID_STATUSES or raw["placement"] not in {"regular", "pinned"}:
            raise ValueError(f"sponsors[{index}] has invalid status or placement")
        pinned = raw["placement"] == "pinned"
        if pinned and (
            raw["status"] != "active" or raw["emphasis"] != "bold"
            or raw["acknowledgement"] != "individual" or raw["kind"] != "monthly"
        ):
            raise ValueError(f"sponsors[{index}] pinned acknowledgement must be current monthly and bold")
        if raw["kind"] == "oneTime" and raw["status"] != "historical":
            raise ValueError(f"sponsors[{index}] one-time acknowledgement must be historical")
        timestamp = raw["firstSupportedAt"]
        if type(timestamp) is not int or timestamp <= 0:
            raise ValueError(f"sponsors[{index}] requires a valid first sponsorship time")
        try:
            started_at = datetime.fromtimestamp(timestamp, timezone.utc).date()
        except (OverflowError, OSError, ValueError) as error:
            raise ValueError(f"sponsors[{index}] has invalid first sponsorship time") from error
        # Only this compatibility adapter emits the old strict tier vocabulary.
        tier = (
            LOVE_TIER if raw["acknowledgement"] == "collective"
            else 200 if pinned else 80 if raw["emphasis"] == "bold" else 30
        )
        sponsors.append(Sponsor(
            name=raw["name"], tier=tier, status=raw["status"], kind=raw["kind"],
            started_at=started_at, ended_at=None, monthly_amount=None,
            url=None, image=None, image_alt=None, source_index=index,
            acknowledgement=raw["acknowledgement"], emphasis=raw["emphasis"],
            placement=raw["placement"], account_key=raw["accountKey"],
            first_supported_at=timestamp,
        ))
    validate_accounts(accounts)
    return sponsors


def _chronological_order(sponsor: Sponsor) -> tuple[int, str | int]:
    return (
        sponsor.first_supported_at or sponsor.started_at.toordinal() * 86400,
        sponsor.account_key if sponsor.account_key is not None else sponsor.source_index,
    )


def build_sections(sponsors: list[Sponsor]) -> SponsorSections:
    current = [
        sponsor
        for sponsor in sponsors
        if sponsor.status == "active" and sponsor.acknowledgement == "individual"
    ]
    collective = [sponsor for sponsor in sponsors if sponsor.acknowledgement == "collective"]
    historical = [
        sponsor
        for sponsor in sponsors
        if sponsor.status == "historical" and sponsor.acknowledgement == "individual"
    ]

    current.sort(key=lambda sponsor: (sponsor.placement != "pinned", *_chronological_order(sponsor)))
    collective.sort(key=_chronological_order)
    historical.sort(key=_chronological_order)
    return SponsorSections(
        current=tuple(current),
        collective=tuple(collective),
        historical=tuple(historical),
    )


def _public_sponsor(sponsor: Sponsor) -> dict[str, object]:
    return {
        "name": sponsor.name,
        "tier": sponsor.tier,
        "kind": sponsor.kind,
    }


def render_public_json(sections: SponsorSections) -> str:
    current = tuple(sponsor for sponsor in sections.current if sponsor.placement != "pinned")
    payload = {
        "schemaVersion": 2,
        # Older clients reject tier 10. Keep it out of all legacy lists.
        "sponsors": [
            _public_sponsor(sponsor)
            for sponsor in sections.featured + current + sections.historical
        ],
        "sections": {
            "featured": [
                _public_sponsor(sponsor) for sponsor in sections.featured
            ],
            "current": [_public_sponsor(sponsor) for sponsor in current],
            "love": [_public_sponsor(sponsor) for sponsor in sections.love],
            "historical": [
                _public_sponsor(sponsor) for sponsor in sections.historical
            ],
        },
    }
    return json.dumps(payload, ensure_ascii=False, indent=2) + "\n"


def render_display_json(sections: SponsorSections) -> str:
    def records(sponsors: tuple[Sponsor, ...]) -> list[dict[str, str]]:
        return [{"name": sponsor.name, "emphasis": sponsor.emphasis,
                 "placement": sponsor.placement} for sponsor in sponsors]

    return json.dumps({
        "schemaVersion": 3,
        "sections": {
            "current": records(sections.current),
            "historical": records(sections.historical),
            "collective": records(sections.collective),
        },
    }, ensure_ascii=False, indent=2) + "\n"


def _featured_html(sponsor: Sponsor) -> str:
    name = html.escape(sponsor.name)
    return f"<strong>{name}</strong>"


def _html_section(sponsors: tuple[Sponsor, ...], messages: dict[str, str]) -> str:
    if not sponsors:
        return f'<p class="sponsor-empty">{messages["empty"]}</p>'
    entries = []
    for sponsor in sponsors:
        name = html.escape(sponsor.name)
        if sponsor.emphasis == "bold":
            name = f"<strong>{name}</strong>"
        entries.append(f"<li>{name}</li>")
    return '<ul class="sponsor-names">\n' + "\n".join(entries) + "\n</ul>"


def _page_context(lang: str, subpage: str) -> dict[str, str]:
    prefix, autonym = LANGUAGES[lang]
    directory = prefix + subpage
    messages = json.loads(_read_text(SITE_SOURCE / "locales" / f"{lang}.json"))
    values = {key: html.escape(value) for key, value in messages.items()}
    alternates, links = [], []
    for tag, (folder, name) in LANGUAGES.items():
        target = folder + subpage
        relative = posixpath.relpath(target or ".", directory or ".") + "/"
        if tag == "zh-Hans" and tag != lang:
            relative += "?lang=zh-Hans"
        current = ' aria-current="page"' if tag == lang else ""
        links.append(f'<li><a href="{relative}" hreflang="{tag}" lang="{tag}"{current}>{name}</a></li>')
        alternates.append(f'<link rel="alternate" hreflang="{tag}" href="{SITE_URL}{target}">')
    alternates.append(f'<link rel="alternate" hreflang="x-default" href="{SITE_URL}{subpage}">')
    alternates.append(f'<link rel="canonical" href="{SITE_URL}{directory}">')
    values.update(
        lang=lang, autonym=autonym, root="../" * directory.count("/"),
        home_url="../" if subpage else "./", section_url="../" if subpage else "",
        sponsors_url="../sponsors/" if subpage else "sponsors/",
        sponsors_current=' aria-current="page"' if subpage == "sponsors/" else "",
        language_links="\n".join(links), alternate_links="\n  ".join(alternates),
    )
    values["header"] = Template(_read_text(SITE_SOURCE / "header.template.html")).substitute(values).rstrip()
    values["policy_links"] = Template(_read_text(SITE_SOURCE / "policy-links.template.html")).substitute(values).strip()
    return values


def render_policy_html(lang: str, slug: str) -> str:
    values = _page_context(lang, slug + "/")
    key = slug.replace("-", "_")
    return Template(_read_text(SITE_SOURCE / "policy.template.html")).substitute(
        values,
        policy_title=values[key],
        policy_date="2027-01-01" if slug == "privacy" else "2026-12-18",
        policy_intro=values[key + "_intro"],
        policy_body=Template(_read_text(SITE_SOURCE / f"{slug}.template.html")).substitute(values).strip(),
    )


def render_home_html(lang: str) -> str:
    values = _page_context(lang, "")
    chinese = lang.startswith("zh-")
    values.update(
        readme="README.md" if chinese else f"README.{lang}.md",
        doc_lang="zh" if chinese else "en",
        tool_anchor="" if chinese else "#english-quick-start",
        android_anchor="android-手机与平板" if chinese else "android-phones-and-tablets",
        manual_anchor="使用说明" if chinese else "usage-guide",
        webdav_anchor="webdav-在线漫画库" if chinese else "webdav-online-library",
    )
    trial_pages = []
    for number in range(1, 5):
        chapter = (number + 1) // 2
        if number == 3:
            trial_pages.append(f'<p class="chapter-boundary"><span>{values["chapter_boundary"]}</span></p>')
        image = f'<img src="{values["root"]}assets/ticket-{number}.webp" width="1536" height="1024" loading="lazy"'
        trial_pages.append(
            f'<figure class="trial-page" data-chapter="{chapter}" data-page="{1 + (number - 1) % 2}">'
            f'<div class="trial-sheet">{image} alt="{values[f"page_alt_{number}"]}"></div>'
            f'<div class="trial-tail" aria-hidden="true">{image} alt=""></div></figure>'
        )
    values["trial_pages"] = "\n                ".join(trial_pages)
    demo_pages = []
    for number in range(1, 5):
        chapter = (number + 1) // 2
        if number == 3:
            demo_pages.append(f'<p class="demo-boundary"><span>{values["chapter_boundary"]}</span></p>')
        priority = ' fetchpriority="high"' if number == 1 else ' loading="lazy"'
        demo_pages.append(
            f'<figure class="demo-page" data-chapter="{chapter}" data-page="{1 + (number - 1) % 2}">'
            f'<img src="{values["root"]}assets/demo-{number}.webp" width="900" height="600"{priority}'
            f' alt="{values[f"page_alt_{number}"]}"></figure>'
        )
    values["demo_pages"] = "\n              ".join(demo_pages)
    for key, suffix in {
        "android_text": "-android.apk",
        "harmony_text": "-harmonyos-arm64-unsigned.hap",
        "windows_text": "-windows-installer.exe",
        "tv_text": "-android-tv.apk",
    }.items():
        values[key] = values[key].format(file=f"<code>{suffix}</code>")
    return Template(_read_text(SITE_SOURCE / "index.template.html")).substitute(values)


def _legacy_display_catalog(sections: SponsorSections) -> dict:
    def item(sponsor: Sponsor) -> dict:
        pinned = sponsor.tier >= 200 and sponsor.kind == "monthly"
        return {"name": sponsor.name, "emphasis": "bold" if pinned else sponsor.emphasis,
                "placement": "pinned" if pinned else "regular"}

    individual = sorted(
        (*sections.current, *sections.historical),
        key=lambda sponsor: (not (sponsor.tier >= 200 and sponsor.kind == "monthly"),
                             -_chronological_order(sponsor)[0], str(_chronological_order(sponsor)[1])),
    )
    collective = sorted(sections.collective, key=lambda sponsor: (-_chronological_order(sponsor)[0], str(_chronological_order(sponsor)[1])))
    return {"schemaVersion": 4, "sections": {"individual": [item(sponsor) for sponsor in individual],
                                           "collective": [item(sponsor) for sponsor in collective]}}


def _acknowledgement_html(records: list[dict]) -> str:
    entries = []
    for record in records:
        name = html.escape(record["name"])
        if record["emphasis"] == "bold":
            name = f"<strong>{name}</strong>"
        entries.append(f"<li>{name}</li>")
    return '<ul class="sponsor-names">\n' + "\n".join(entries) + "\n</ul>" if entries else ""


def render_sponsors_html(sections: SponsorSections, lang: str = "zh-Hans", *, catalog: dict | None = None) -> str:
    messages = _page_context(lang, "sponsors/")
    template = Template(_read_text(SITE_SOURCE / "sponsors.template.html"))
    catalog = catalog or _legacy_display_catalog(sections)
    individual = catalog["sections"]["individual"]
    pinned = [record for record in individual if record["placement"] == "pinned"]
    regular = [record for record in individual if record["placement"] != "pinned"]
    separator = '<hr class="sponsor-divider">' if pinned and regular else ""
    fallback = _acknowledgement_html(pinned) + separator + _acknowledgement_html(regular)
    source_updates = []
    for source, timestamp in catalog.get("sourceUpdates", {}).items():
        label = messages["afdian_name"] if source == "afdian" else "Ko-fi"
        value = html.escape(timestamp)
        timestamp_html = f'<time datetime="{value}" data-sponsor-time>{value}</time>'
        source_updates.append(f'<span>{messages["source_updated"].format(source=label, time=timestamp_html)}</span>')
    return template.substitute(
        messages,
        source_updates="".join(source_updates),
        individual_fallback=fallback or f'<p class="sponsor-empty">{messages["empty"]}</p>',
        sponsor_data=json.dumps(
            catalog, ensure_ascii=False
        ).replace("<", "\\u003c").replace(">", "\\u003e").replace("&", "\\u0026"),
        collective_fallback=_acknowledgement_html(catalog["sections"]["collective"]),
    )


def render_readme_featured(
    sections: SponsorSections,
    label: str = "单独鸣谢",
) -> str:
    if not sections.featured:
        return ""
    sponsors = "\n  &nbsp;&nbsp;\n  ".join(
        _featured_html(sponsor) for sponsor in sections.featured
    )
    return f"""<div align="center">
  <sub>{html.escape(label)}</sub><br><br>
  {sponsors}
</div>"""


def replace_marked_block(content: str, replacement: str) -> str:
    start = content.find(README_START)
    end = content.find(README_END)
    if start == -1 or end == -1 or end < start:
        raise ValueError("README featured sponsor markers are missing or invalid")
    end += len(README_END)
    block = README_START
    if replacement:
        block += f"\n{replacement.rstrip()}\n"
    else:
        block += "\n"
    block += README_END
    return content[:start] + block + content[end:]


def readme_updates(sections: SponsorSections) -> dict[str, str]:
    updates = {}
    for path, label in README_LABELS.items():
        current = _read_text(path)
        updated = replace_marked_block(current, render_readme_featured(sections, label))
        if updated != current:
            updates[path.name] = updated
    return updates


def public_names(payload: object) -> Counter[str]:
    if not isinstance(payload, dict) or payload.get("schemaVersion") != 2:
        raise ValueError("Expected a version 2 public sponsor catalog")
    sections = payload.get("sections")
    if not isinstance(sections, dict) or sections.keys() != SECTION_TIERS.keys():
        raise ValueError("Public sponsor catalog must contain all four sections")
    names: Counter[str] = Counter()
    for section, tiers in SECTION_TIERS.items():
        records = sections[section]
        if not isinstance(records, list):
            raise ValueError(f"Public sponsor section {section} must be a list")
        for record in records:
            if not isinstance(record, dict) or set(record) != {"name", "tier", "kind"}:
                raise ValueError(f"Invalid sponsor record in {section}")
            name = record["name"]
            if (
                not isinstance(name, str) or not name.strip()
                or type(record["tier"]) is not int or record["tier"] not in tiers
                or record["kind"] not in ("monthly", "oneTime")
            ):
                raise ValueError(f"Invalid sponsor fields in {section}")
            names[name] += 1
    return names


def _read_published_file(filename: str, *, allow_missing: bool = False) -> bytes | None:
    request = Request(
        f"{SITE_URL}{filename}?v={time.time_ns()}",
        headers={"Cache-Control": "no-cache"},
    )
    try:
        with urlopen(request, timeout=20) as response:
            return response.read()
    except HTTPError as error:
        error.close()
        if allow_missing and error.code == 404:
            return None
        raise


def build_static_site_files() -> dict[str, bytes]:
    files = {name: path.read_bytes() for name, path in STATIC_SITE_FILES.items()}
    title = "春日车票"
    metadata = {"title": title, "author": "VeneraNext", "tags": []}
    entries = {
        "metadata.json": json.dumps(metadata, ensure_ascii=False).encode("utf-8"),
        "cover.jpg": (SITE_SOURCE / "samples" / "spring-ticket-cover.jpg").read_bytes(),
        "第 1 话/01.webp": files["assets/ticket-1.webp"],
        "第 1 话/02.webp": files["assets/ticket-2.webp"],
        "第 2 话/01.webp": files["assets/ticket-3.webp"],
        "第 2 话/02.webp": files["assets/ticket-4.webp"],
    }
    buffer = BytesIO()
    with ZipFile(buffer, "w") as archive:
        for name, content in entries.items():
            # Preserve the original archive headers across repeat builds and hosts.
            member = ZipInfo(f"{title}/{name}", date_time=(2026, 11, 30, 0, 0, 0))
            member.create_system = 0
            archive.writestr(member, content)
    files["downloads/spring-ticket.cbz"] = buffer.getvalue()
    sample = (ROOT / "spec/comic-subtitles/fixtures/mountain-path-0.1.cbz").read_bytes()
    files["downloads/mountain-path.cbz"] = sample
    with ZipFile(BytesIO(sample)) as archive:
        files["assets/mountain-path.png"] = archive.read("0001.png")
    return files


def main(argv: list[str] | None = None) -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--site-dir", type=Path, required=True)
    parser.add_argument("--update-index", type=Path)
    parser.add_argument("--repo-updates-dir", type=Path, required=True)
    parser.add_argument("--github-output", type=Path)
    parser.add_argument("--preview-baseline", type=Path)
    parser.add_argument("--bootstrap-pages", action="store_true")
    parser.add_argument("--allow-removal", action="store_true")
    parser.add_argument("--refresh-compatibility", action="store_true")
    args = parser.parse_args(argv)

    source = json.loads(_read_text(args.source))
    parsed = parse_source(source)
    legacy_json = _read_text(LEGACY_PATH)
    published_json = _read_published_file("sponsors.json", allow_missing=args.bootstrap_pages)
    baseline_json = legacy_json if published_json is None else published_json.decode("utf-8")
    baseline = json.loads(baseline_json)
    state_files = {}
    previous_hidden: set[str] = set()
    current_hidden: set[str] = set()
    latest_catalog = None
    if source.get("schemaVersion") == 2:
        state = source.get("identityState")
        if (
            not isinstance(state, dict)
            or set(state) != {"schemaVersion", "accounts", "hiddenAccountKeys", "signature"}
            or state["schemaVersion"] != 1
            or not isinstance(state["signature"], str) or len(state["signature"]) != 64
        ):
            raise ValueError("Version 2 source requires a signed identity state")
        state_accounts = validate_accounts(state["accounts"])
        hidden = set(validate_keys(state["hiddenAccountKeys"]))
        if any((item["name"] is None) != (item["key"] in hidden) for item in state_accounts):
            raise ValueError("Hidden sponsor state must omit the nickname")
        # Validate the original Afdian source before applying merged visibility.
        # Its identity state retains Afdian's own choice so a Ko-fi restoration
        # can reveal the linked account without changing Afdian's private state.
        expected_accounts = [{
            "key": sponsor.account_key, "name": sponsor.name,
            "acknowledgement": sponsor.acknowledgement, "emphasis": sponsor.emphasis,
            "firstSupportedAt": sponsor.first_supported_at, "kind": sponsor.kind,
        } for sponsor in parsed]
        public_state_accounts = [item for item in state_accounts if item["name"] is not None]
        if sorted(public_state_accounts, key=lambda item: item["key"]) != sorted(expected_accounts, key=lambda item: item["key"]):
            raise ValueError("Signed identity state does not match the sponsor source")
        envelope = source.get("publishedIdentityState")
        secret = os.environ.get("AFDIAN_IDENTITY_SECRET", "").strip() or os.environ.get("AFDIAN_API_TOKEN", "").strip()
        if open_state(envelope, secret) != state:
            raise ValueError("Encrypted identity state does not match the sponsor source")
        state_files[STATE_FILENAME] = (json.dumps(
            envelope, ensure_ascii=False, indent=2
        ) + "\n").encode("utf-8")
        latest_baseline = _read_published_file("sponsors-v4.json", allow_missing=True)
        previous_acknowledgements = _read_published_file(ACKNOWLEDGEMENT_STATE_FILENAME, allow_missing=True)
        if latest_baseline is not None and previous_acknowledgements is None:
            raise ValueError("Published acknowledgements are missing their encrypted identity state")
        previous_acknowledgements = None if previous_acknowledgements is None else json.loads(previous_acknowledgements)
        if previous_acknowledgements is not None:
            previous_state = open_acknowledgement_state(previous_acknowledgements, secret)
            previous_catalog = render_acknowledgement_catalog(previous_state)
            if latest_baseline is None or json.loads(latest_baseline) != previous_catalog:
                raise ValueError("Published acknowledgements and encrypted identity state disagree")
            previous_hidden = hidden_identity_keys(previous_state)
        raw_kofi = os.environ.get("KOFI_SPONSORS_JSON", "").strip()
        recent = source.get("recentContributions")
        if recent is not None:
            verify_recent_contributions(recent, source.get("recentContributionsSignature"), secret)
        if recent is None:
            recent = [{"accountKey": sponsor.account_key,
                       "lastSupportedAt": sponsor.first_supported_at,
                       "totalPaidCents": 0,
                       "highestMonthlyTier": sponsor.tier if sponsor.kind == "monthly" else 0}
                      for sponsor in parsed]
        latest_catalog, acknowledgement_envelope = build_acknowledgements(
            state_accounts, recent, secret=secret, now=datetime.now(timezone.utc),
            kofi_document=None if not raw_kofi else json.loads(raw_kofi),
            previous_envelope=previous_acknowledgements,
            revoked_keys=tuple(source.get("revokedAccountKeys", [])),
            revealed_keys=tuple(source.get("revealedAccountKeys", [])),
            allow_correction=args.allow_removal or args.preview_baseline is not None,
        )
        current_hidden = hidden_identity_keys(open_acknowledgement_state(acknowledgement_envelope, secret))
        state_files[ACKNOWLEDGEMENT_STATE_FILENAME] = (json.dumps(
            acknowledgement_envelope, ensure_ascii=False, indent=2
        ) + "\n").encode("utf-8")

    globally_hidden_names = Counter(sponsor.name for sponsor in parsed if sponsor.account_key in current_hidden)
    parsed = [sponsor for sponsor in parsed if sponsor.account_key not in current_hidden]
    sections = build_sections(parsed)
    catalog_json = render_public_json(sections)
    catalog = json.loads(catalog_json)
    current_names = public_names(catalog)
    baseline_names = public_names(baseline)
    baseline_accounts = source.get("baselineAccounts")
    approved_removed_names: Counter[str] = Counter()
    renamed_names: Counter[str] = Counter()
    if baseline_accounts is not None:
        baseline_accounts = [
            {**account, "name": None} if account["key"] in previous_hidden else account
            for account in validate_accounts(baseline_accounts)
        ]
        if Counter(item["name"] for item in baseline_accounts if item["name"] is not None) != baseline_names:
            raise ValueError("Published sponsor catalog and signed identity baseline disagree")
        current_by_key = {sponsor.account_key: sponsor for sponsor in parsed}
        revoked = set(source.get("revokedAccountKeys", [])) | current_hidden
        removed = Counter()
        for account in baseline_accounts:
            if account["name"] is None:
                continue
            current = current_by_key.get(account["key"])
            if current is None:
                if account["key"] in revoked:
                    approved_removed_names[account["name"]] += 1
                else:
                    removed[account["name"]] += 1
            elif current.name != account["name"]:
                renamed_names[account["name"]] += 1
    else:
        # Before account identities are migrated, retain the existing conservative
        # nickname/count check. Later renames are checked by account, not nickname.
        approved_removed_names = baseline_names & globally_hidden_names
        removed = baseline_names - current_names - approved_removed_names

    refresh_legacy = (
        args.refresh_compatibility or args.allow_removal
        or bool(approved_removed_names) or bool(globally_hidden_names)
    )
    if refresh_legacy and baseline_accounts is None:
        # The authoritative Pages identity baseline already protects membership.
        # Older snapshots can contain aliases from several renames.
        removed |= (
            public_names(json.loads(legacy_json)) - current_names
            - approved_removed_names - renamed_names
        )
    if removed and not (args.preview_baseline or args.allow_removal):
        raise ValueError(
            f"Sync would remove or replace {removed.total()} existing public "
            "entries. Review a preview before enabling allow_removal."
        )

    repo_updates = readme_updates(sections)
    if refresh_legacy and legacy_json != catalog_json:
        repo_updates[LEGACY_PATH.name] = catalog_json

    site_files = build_static_site_files()
    site_files.update(state_files)
    site_files["sponsors-v3.json"] = render_display_json(sections).encode("utf-8")
    if latest_catalog is None:
        latest_catalog = _legacy_display_catalog(sections)
    for lang, (prefix, _) in LANGUAGES.items():
        site_files[prefix + "index.html"] = render_home_html(lang).encode("utf-8")
        site_files[prefix + "sponsors/index.html"] = render_sponsors_html(sections, lang, catalog=latest_catalog).encode("utf-8")
        for slug in ("privacy", "code-signing"):
            site_files[f"{prefix}{slug}/index.html"] = render_policy_html(lang, slug).encode("utf-8")
    site_files["sponsors-v4.json"] = (json.dumps(latest_catalog, ensure_ascii=False, indent=2) + "\n").encode("utf-8")
    if args.update_index is not None:
        site_files["update-releases.json"] = args.update_index.read_bytes()
    changed = published_json is None or baseline != catalog or any(
        _read_published_file(name, allow_missing=True) != content
        for name, content in site_files.items()
    )
    site_files["sponsors.json"] = catalog_json.encode("utf-8")
    for name, content in site_files.items():
        path = args.site_dir / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
    if args.preview_baseline:
        args.preview_baseline.write_text(baseline_json, encoding="utf-8")
    if repo_updates:
        args.repo_updates_dir.mkdir(parents=True, exist_ok=True)
        for name, content in repo_updates.items():
            (args.repo_updates_dir / name).write_text(content, encoding="utf-8")

    print(f"Baseline: {'legacy GitHub snapshot' if published_json is None else 'GitHub Pages'}")
    print(f"Public entries removed or replaced: {removed.total()}")
    print(f"Account nicknames updated: {renamed_names.total()}")
    print(f"Confirmed display withdrawals: {approved_removed_names.total()}")
    print(f"Pages deployment needed: {changed}")
    print(f"Compatibility files changed: {', '.join(repo_updates) or 'none'}")
    if args.github_output:
        with args.github_output.open("a", encoding="utf-8") as output:
            output.write(f"site_changed={str(changed).lower()}\n")
            output.write(f"repo_changed={str(bool(repo_updates)).lower()}\n")


if __name__ == "__main__":
    main()
