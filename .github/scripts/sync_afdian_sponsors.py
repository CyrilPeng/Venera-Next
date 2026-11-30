"""Synchronize the normalized sponsor source from Afdian OpenAPI.

Secrets are read from ``AFDIAN_USER_ID`` and ``AFDIAN_API_TOKEN``. Public names
come from the sponsor's Afdian account. For one-time acknowledgements, record
consenting supporters in ``AFDIAN_ONE_TIME_PUBLIC_USER_IDS`` (comma-separated
Afdian user IDs). Record opt-outs in ``AFDIAN_HIDDEN_USER_IDS`` in the same
format so the choice follows the account when its nickname changes. The script
never writes user IDs, avatars, or raw order data to the public catalog.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import time
from collections import Counter
from dataclasses import dataclass
from datetime import datetime, timedelta
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Callable
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

ROOT = Path(__file__).resolve().parents[2]
CONFIG_PATH = ROOT / ".github" / "data" / "afdian_sync.json"

AFDIAN_API_ROOT = "https://ifdian.net/api/open"
LOVE_TIER = 10
MONTHLY_TIERS = {LOVE_TIER, 30, 80, 200}
SHANGHAI = ZoneInfo("Asia/Shanghai")


class AfdianApiError(RuntimeError):
    pass


@dataclass(frozen=True)
class SyncConfig:
    grace_days: int
    one_time_minimum: Decimal
    plan_tiers: dict[str, int]
    profiles: dict[str, dict[str, object]]


@dataclass(frozen=True)
class SyncResult:
    payload: dict[str, object]
    sponsor_count: int
    order_count: int
    published_count: int
    skipped_without_name: int
    unknown_plan_ids: tuple[str, ...]
    love_order_fallback_count: int
    love_diagnostics: dict[str, object] | None = None


def _read_json(path: Path) -> object:
    return json.loads(path.read_bytes().decode("utf-8-sig"))


def _decimal(value: object) -> Decimal | None:
    if value is None or isinstance(value, bool):
        return None
    try:
        return Decimal(str(value))
    except InvalidOperation:
        return None


def _int(value: object) -> int | None:
    if isinstance(value, bool):
        return None
    try:
        return int(value)
    except (TypeError, ValueError):
        return None


def _non_empty_string(value: object) -> str | None:
    if not isinstance(value, str):
        return None
    value = value.strip()
    return value or None


def load_config(path: Path = CONFIG_PATH) -> SyncConfig:
    payload = _read_json(path)
    if not isinstance(payload, dict) or payload.get("schemaVersion") != 1:
        raise ValueError("Afdian sync config schemaVersion must be 1")

    grace_days = payload.get("graceDays", 2)
    if type(grace_days) is not int or not 0 <= grace_days <= 14:
        raise ValueError("graceDays must be an integer between 0 and 14")
    one_time_minimum = _decimal(payload.get("oneTimeMinimum", 30))
    if one_time_minimum is None or one_time_minimum <= 0:
        raise ValueError("oneTimeMinimum must be a positive number")

    raw_plan_tiers = payload.get("planTiers", {})
    if not isinstance(raw_plan_tiers, dict):
        raise ValueError("planTiers must be an object")
    plan_tiers: dict[str, int] = {}
    for plan_id, tier in raw_plan_tiers.items():
        if not isinstance(plan_id, str) or not plan_id:
            raise ValueError("planTiers keys must be non-empty plan IDs")
        if type(tier) is not int or tier not in MONTHLY_TIERS:
            raise ValueError("planTiers values must be 10, 30, 80, or 200")
        plan_tiers[plan_id] = tier

    profiles = payload.get("profiles", {})
    if not isinstance(profiles, dict):
        raise ValueError("profiles must be an object")
    for name, profile in profiles.items():
        if not isinstance(name, str) or not name or not isinstance(profile, dict):
            raise ValueError("profiles must map public names to objects")
        unknown = set(profile) - {"displayName", "hidden", "url", "image", "imageAlt"}
        if unknown:
            raise ValueError(f"profile {name!r} has unknown fields: {sorted(unknown)}")
        if "hidden" in profile and not isinstance(profile["hidden"], bool):
            raise ValueError(f"profile {name!r}.hidden must be a boolean")
        for field in ("displayName", "url", "image", "imageAlt"):
            if field in profile and not _non_empty_string(profile[field]):
                raise ValueError(f"profile {name!r}.{field} must be a non-empty string")

    return SyncConfig(
        grace_days=grace_days,
        one_time_minimum=one_time_minimum,
        plan_tiers=plan_tiers,
        profiles=profiles,
    )


def build_signed_payload(
    user_id: str,
    token: str,
    params: dict[str, object],
    timestamp: int,
) -> dict[str, object]:
    params_json = json.dumps(params, ensure_ascii=False, separators=(",", ":"))
    signature_text = f"{token}params{params_json}ts{timestamp}user_id{user_id}"
    return {
        "user_id": user_id,
        "params": params_json,
        "ts": timestamp,
        "sign": hashlib.md5(signature_text.encode("utf-8")).hexdigest(),
    }


class AfdianClient:
    def __init__(
        self,
        user_id: str,
        token: str,
        *,
        clock: Callable[[], float] = time.time,
        sleep: Callable[[float], None] = time.sleep,
    ) -> None:
        self.user_id = user_id
        self.token = token
        self.clock = clock
        self.sleep = sleep

    def request(self, endpoint: str, params: dict[str, object]) -> dict[str, object]:
        last_error: BaseException | None = None
        for attempt in range(3):
            payload = build_signed_payload(
                self.user_id,
                self.token,
                params,
                int(self.clock()),
            )
            request = Request(
                f"{AFDIAN_API_ROOT}/{endpoint}",
                data=json.dumps(payload, ensure_ascii=False).encode("utf-8"),
                headers={
                    "Accept": "application/json",
                    "Content-Type": "application/json; charset=utf-8",
                    "User-Agent": "VeneraNext-Sponsor-Sync/1.0",
                },
                method="POST",
            )
            try:
                with urlopen(request, timeout=30) as response:
                    result = json.loads(response.read().decode("utf-8"))
                if not isinstance(result, dict):
                    raise AfdianApiError("Afdian returned a non-object response")
                if result.get("ec") != 200:
                    if result.get("ec") == 400002 and attempt < 2:
                        self.sleep(2**attempt)
                        continue
                    raise AfdianApiError(
                        f"Afdian {endpoint} failed: ec={_int(result.get('ec'))}"
                    )
                data = result.get("data")
                if endpoint == "ping" and not isinstance(data, dict):
                    return {}
                if not isinstance(data, dict):
                    raise AfdianApiError(
                        f"Afdian {endpoint} response has no data object"
                    )
                return data
            except (HTTPError, URLError, TimeoutError, json.JSONDecodeError) as error:
                last_error = error
                if attempt < 2:
                    self.sleep(2**attempt)
        raise AfdianApiError(f"Afdian {endpoint} request failed") from last_error

    def ping(self) -> None:
        # Afdian's ping endpoint requires a non-empty JSON object. This is
        # the parameter used by the official signature validation example.
        self.request("ping", {"a": 333})

    def query_all(self, endpoint: str) -> list[dict[str, object]]:
        items: list[dict[str, object]] = []
        page = 1
        while True:
            data = self.request(endpoint, {"page": page, "per_page": 100})
            page_items = data.get("list")
            if not isinstance(page_items, list) or not all(
                isinstance(item, dict) for item in page_items
            ):
                raise AfdianApiError(f"Afdian {endpoint} returned an invalid list")
            items.extend(page_items)
            total_page = _int(data.get("total_page"))
            if total_page is None or total_page < 1:
                total_page = 1
            if page >= total_page:
                return items
            page += 1
            if page > 1000:
                raise AfdianApiError(
                    f"Afdian {endpoint} pagination exceeded 1000 pages"
                )


def _account_nickname(value: object) -> str | None:
    name = _non_empty_string(value)
    if name is None or len(name) > 40 or len(name.splitlines()) != 1:
        return None
    if any(ord(character) < 32 for character in name):
        return None
    if "http://" in name.lower() or "https://" in name.lower():
        return None
    return name


def _plan_monthly_amount(plan: dict[str, object]) -> Decimal | None:
    amount = _decimal(plan.get("price")) or _decimal(plan.get("show_price"))
    if amount is None or amount <= 0:
        return None
    pay_month = _int(plan.get("pay_month")) or 1
    normalized = amount / pay_month
    if normalized in MONTHLY_TIERS:
        return normalized
    return amount


def _tier_for_plan(
    plan: object,
    config: SyncConfig,
    unknown_plan_ids: set[str],
) -> tuple[int | None, Decimal | None]:
    if not isinstance(plan, dict):
        return None, None
    plan_id = _non_empty_string(plan.get("plan_id"))
    amount = _plan_monthly_amount(plan)
    if plan_id and plan_id in config.plan_tiers:
        return config.plan_tiers[plan_id], amount
    if amount is not None and amount == amount.to_integral_value():
        inferred = int(amount)
        if inferred in MONTHLY_TIERS:
            return inferred, amount
    if plan_id:
        unknown_plan_ids.add(plan_id)
    return None, amount


def _timestamp_date(value: object) -> str | None:
    timestamp = _int(value)
    if timestamp is None or timestamp <= 0:
        return None
    return datetime.fromtimestamp(timestamp, SHANGHAI).date().isoformat()


def _valid_order(order: dict[str, object]) -> bool:
    return _int(order.get("status")) == 2


def _summarize_love_orders(
    order_rows: list[dict[str, object]],
    plan_tiers: dict[str, int],
    love_orders_by_user: Counter[str],
    records_by_user: dict[str, dict[str, object]],
    skipped_by_user: dict[str, str],
    love_order_fallback_count: int,
) -> dict[str, object]:
    custom_accounts: set[str] = set()
    custom_orders = 0
    other_plan_orders = 0
    for order in order_rows:
        user_id = _non_empty_string(order.get("user_id"))
        if (
            not user_id
            or not _valid_order(order)
            or _int(order.get("product_type")) != 0
            or _decimal(order.get("total_amount")) != LOVE_TIER
        ):
            continue
        plan_id = _non_empty_string(order.get("plan_id"))
        if plan_id is None:
            custom_orders += 1
            custom_accounts.add(user_id)
        elif plan_tiers.get(plan_id) != LOVE_TIER:
            other_plan_orders += 1

    coverage: Counter[str] = Counter()
    for account in love_orders_by_user:
        record = records_by_user.get(account)
        if record is None:
            category = skipped_by_user.get(account, "missing_from_sponsor_api")
        elif record["tier"] == LOVE_TIER:
            category = "in_love_list"
        else:
            category = "in_other_lists"
        coverage[category] += 1
    return {
        "love_plan_orders": sum(love_orders_by_user.values()),
        "love_plan_accounts": len(love_orders_by_user),
        "love_plan_account_coverage": dict(sorted(coverage.items())),
        "custom_paid_ten_yuan_orders": custom_orders,
        "custom_paid_ten_yuan_accounts": len(custom_accounts),
        "other_plan_paid_ten_yuan_orders": other_plan_orders,
        "published_love_accounts": sum(
            record["tier"] == LOVE_TIER for record in records_by_user.values()
        ),
        "published_love_accounts_recovered_from_orders": love_order_fallback_count,
    }


def _profile_fields(
    original_name: str,
    config: SyncConfig,
    *,
    featured: bool,
) -> tuple[str, dict[str, object]] | None:
    profile = config.profiles.get(original_name, {})
    if profile.get("hidden") is True:
        return None
    display_name = _non_empty_string(profile.get("displayName")) or original_name
    fields: dict[str, object] = {}
    if featured:
        for field in ("url", "image", "imageAlt"):
            value = _non_empty_string(profile.get(field))
            if value:
                fields[field] = value
    return display_name, fields


def build_sponsor_source(
    sponsor_rows: list[dict[str, object]],
    order_rows: list[dict[str, object]],
    config: SyncConfig,
    *,
    now: datetime,
    one_time_public_user_ids: frozenset[str] = frozenset(),
    hidden_user_ids: frozenset[str] = frozenset(),
    diagnose_love: bool = False,
) -> SyncResult:
    if now.tzinfo is None:
        raise ValueError("now must be timezone-aware")
    now = now.astimezone(SHANGHAI)
    qualifying_one_time_users: set[str] = set()
    love_orders_by_user: Counter[str] = Counter()
    for order in order_rows:
        user_id = _non_empty_string(order.get("user_id"))
        if user_id is None or not _valid_order(order):
            continue
        plan_id = _non_empty_string(order.get("plan_id"))
        product_type = _int(order.get("product_type"))
        if product_type == 0 and plan_id and config.plan_tiers.get(plan_id) == LOVE_TIER:
            love_orders_by_user[user_id] += 1
        elif (
            user_id in one_time_public_user_ids
            and not plan_id
            and (product_type or 0) == 0
            and (_decimal(order.get("total_amount")) or Decimal(0))
            >= config.one_time_minimum
        ):
            qualifying_one_time_users.add(user_id)

    records_by_user: dict[str, dict[str, object]] = {}
    skipped_by_user: dict[str, str] = {}
    unknown_plan_ids: set[str] = set()
    skipped_without_name = 0
    love_order_fallback_count = 0
    for sponsor in sponsor_rows:
        user = sponsor.get("user")
        if not isinstance(user, dict):
            continue
        user_id = _non_empty_string(user.get("user_id"))
        if user_id is None or user_id in records_by_user:
            continue
        if user_id in hidden_user_ids:
            skipped_by_user[user_id] = "hidden"
            continue

        plans = sponsor.get("sponsor_plans")
        if not isinstance(plans, list):
            plans = []
        current_plan = sponsor.get("current_plan")
        current_tier, current_amount = _tier_for_plan(
            current_plan, config, unknown_plan_ids
        )
        current_expire = (
            _int(current_plan.get("expire_time"))
            if isinstance(current_plan, dict)
            else None
        )

        recognized_plans: list[tuple[int, int | None]] = []
        for plan in [*plans, current_plan]:
            tier, _ = _tier_for_plan(plan, config, unknown_plan_ids)
            if tier is not None and isinstance(plan, dict):
                recognized_plans.append((tier, _int(plan.get("expire_time"))))

        has_one_time_acknowledgement = user_id in qualifying_one_time_users
        has_love_order = user_id in love_orders_by_user
        if not (recognized_plans or has_one_time_acknowledgement or has_love_order):
            skipped_by_user[user_id] = "no_recognized_plan"
            continue

        higher_plans = [plan for plan in recognized_plans if plan[0] != LOVE_TIER]
        # Keep the existing acknowledgement when a higher-tier sponsor switches
        # to the ¥10 tier. Publish only one record per Afdian account.
        historical_plans = higher_plans or (
            [] if has_one_time_acknowledgement else recognized_plans
        )
        active = (
            current_tier is not None
            and (
                current_tier != LOVE_TIER
                or not (higher_plans or has_one_time_acknowledgement)
            )
            and current_expire is not None
            and datetime.fromtimestamp(current_expire, SHANGHAI)
            + timedelta(days=config.grace_days)
            >= now
        )

        original_name = _account_nickname(user.get("name"))
        if original_name is None:
            skipped_without_name += 1
            skipped_by_user[user_id] = "no_valid_nickname"
            continue

        started_at = (
            _timestamp_date(sponsor.get("first_pay_time"))
            or _timestamp_date(sponsor.get("create_time"))
            or _timestamp_date(sponsor.get("last_pay_time"))
        )
        if started_at is None:
            skipped_by_user[user_id] = "missing_dates"
            continue

        profile_result = _profile_fields(
            original_name, config, featured=active and current_tier == 200
        )
        if profile_result is None:
            skipped_by_user[user_id] = "hidden"
            continue
        name, profile_fields = profile_result

        if active:
            tier = current_tier
            assert tier is not None
            amount = current_amount or Decimal(tier)
            monthly_amount = max(tier, int(amount))
            record: dict[str, object] = {
                "name": name,
                "tier": tier,
                "status": "active",
                "kind": "monthly",
                "startedAt": started_at,
                "monthlyAmount": monthly_amount,
                **profile_fields,
            }
        elif historical_plans or (has_love_order and not has_one_time_acknowledgement):
            tier = max((plan[0] for plan in historical_plans), default=LOVE_TIER)
            expire_times = [expire for _, expire in historical_plans if expire]
            ended_at = None
            if historical_plans:
                ended_at = _timestamp_date(
                    max(expire_times) if expire_times else sponsor.get("last_pay_time")
                )
            if ended_at is None and not (tier == LOVE_TIER and has_love_order):
                skipped_by_user[user_id] = "missing_dates"
                continue
            record = {
                "name": name,
                "tier": tier,
                "status": "historical",
                "kind": "monthly",
                "startedAt": started_at,
                "monthlyAmount": tier,
            }
            if ended_at is None:
                love_order_fallback_count += 1
            else:
                record["endedAt"] = ended_at
        else:
            record = {
                "name": name,
                "tier": 30,
                "status": "historical",
                "kind": "oneTime",
                "startedAt": started_at,
            }
        records_by_user[user_id] = record

    records = sorted(
        records_by_user.values(),
        key=lambda record: (str(record["startedAt"]), str(record["name"]).casefold()),
    )
    payload: dict[str, object] = {"schemaVersion": 1, "sponsors": records}
    return SyncResult(
        payload=payload,
        sponsor_count=len(sponsor_rows),
        order_count=len(order_rows),
        published_count=len(records),
        skipped_without_name=skipped_without_name,
        unknown_plan_ids=tuple(sorted(unknown_plan_ids)),
        love_order_fallback_count=love_order_fallback_count,
        love_diagnostics=(
            _summarize_love_orders(
                order_rows,
                config.plan_tiers,
                love_orders_by_user,
                records_by_user,
                skipped_by_user,
                love_order_fallback_count,
            )
            if diagnose_love
            else None
        ),
    )


def _env_user_ids(name: str) -> frozenset[str]:
    return frozenset(
        value.strip() for value in os.environ.get(name, "").split(",") if value.strip()
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument(
        "--output",
        type=Path,
        help="temporary file for the normalized sponsor source",
    )
    parser.add_argument(
        "--diagnose-love",
        action="store_true",
        help="compare ¥10 plan orders with sponsor records and report counts",
    )
    parser.add_argument(
        "--as-of",
        help="override synchronization time using an ISO-8601 timestamp",
    )
    args = parser.parse_args()
    if not args.diagnose_love and args.output is None:
        parser.error("--output is required for synchronization")

    user_id = os.environ.get("AFDIAN_USER_ID", "").strip()
    token = os.environ.get("AFDIAN_API_TOKEN", "").strip()
    if not user_id or not token:
        raise SystemExit("AFDIAN_USER_ID and AFDIAN_API_TOKEN are required")

    config = load_config()
    one_time_public_user_ids = _env_user_ids("AFDIAN_ONE_TIME_PUBLIC_USER_IDS")
    hidden_user_ids = _env_user_ids("AFDIAN_HIDDEN_USER_IDS")
    now = datetime.fromisoformat(args.as_of) if args.as_of else datetime.now(SHANGHAI)
    if now.tzinfo is None:
        now = now.replace(tzinfo=SHANGHAI)

    client = AfdianClient(user_id, token)
    client.ping()
    sponsor_rows = client.query_all("query-sponsor")
    has_love_plan = LOVE_TIER in config.plan_tiers.values()
    order_rows = (
        client.query_all("query-order")
        if has_love_plan or one_time_public_user_ids or args.diagnose_love
        else []
    )
    result = build_sponsor_source(
        sponsor_rows,
        order_rows,
        config,
        now=now,
        one_time_public_user_ids=one_time_public_user_ids,
        hidden_user_ids=hidden_user_ids,
        diagnose_love=args.diagnose_love,
    )
    if args.diagnose_love:
        print("Love tier reconciliation: " + json.dumps(result.love_diagnostics))
        return

    args.output.write_text(
        json.dumps(result.payload, ensure_ascii=False, indent=2) + "\n",
        encoding="utf-8",
    )

    print(f"Afdian sponsors fetched: {result.sponsor_count}")
    print(f"Afdian orders fetched: {result.order_count}")
    print(f"Public sponsors generated: {result.published_count}")
    print(f"Love tier accounts recovered from orders: {result.love_order_fallback_count}")
    print(
        f"Sponsors skipped without a valid Afdian nickname: {result.skipped_without_name}"
    )
    if result.unknown_plan_ids:
        print(
            "Unknown plan IDs (add them to afdian_sync.json if price inference is insufficient): "
            + ", ".join(result.unknown_plan_ids)
        )


if __name__ == "__main__":
    main()
