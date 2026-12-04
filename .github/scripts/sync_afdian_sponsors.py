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
from datetime import datetime
from decimal import Decimal, InvalidOperation
from pathlib import Path
from typing import Callable
from urllib.error import HTTPError, URLError
from urllib.request import Request, urlopen
from zoneinfo import ZoneInfo

from sponsor_identity_state import STATE_FILENAME, account_key, open_state, seal_state, sign_state, verify_state
from sponsor_acknowledgements import sign_recent_contributions

ROOT = Path(__file__).resolve().parents[2]
CONFIG_PATH = ROOT / ".github" / "data" / "afdian_sync.json"

AFDIAN_API_ROOT = "https://ifdian.net/api/open"
LOVE_TIER = 10
MONTHLY_TIERS = {LOVE_TIER, 30, 80, 200}
SHANGHAI = ZoneInfo("Asia/Shanghai")
SITE_URL = "https://cyrilpeng.github.io/Venera-Next/"


class AfdianApiError(RuntimeError):
    pass


@dataclass(frozen=True)
class SyncConfig:
    collective_one_time_maximum: Decimal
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
        amount = Decimal(str(value))
        return amount if amount.is_finite() else None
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
    if not isinstance(payload, dict) or payload.get("schemaVersion") != 2:
        raise ValueError("Afdian sync config schemaVersion must be 2")

    collective_maximum = _decimal(payload.get("collectiveOneTimeMaximum", 10))
    if collective_maximum is None or collective_maximum <= 0:
        raise ValueError("collectiveOneTimeMaximum must be a positive number")

    raw_plan_tiers = payload.get("planTiers", {})
    if not isinstance(raw_plan_tiers, dict):
        raise ValueError("planTiers must be an object")
    plan_tiers: dict[str, int] = {}
    for plan_id, tier in raw_plan_tiers.items():
        if not isinstance(plan_id, str) or not plan_id:
            raise ValueError("planTiers keys must be non-empty plan IDs")
        if type(tier) is not int or (tier not in MONTHLY_TIERS and tier < 200):
            raise ValueError("planTiers values must be 10, 30, 80, or at least 200")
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
        collective_one_time_maximum=collective_maximum,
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
    if normalized in MONTHLY_TIERS or normalized >= 200:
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
        if inferred in MONTHLY_TIERS or inferred >= 200:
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


def _recent_contributions(
    accounts: list[dict[str, object]],
    rows_by_user: dict[str, list[dict[str, object]]],
    orders_by_user: dict[str, list[dict[str, object]]],
    plan_tiers: dict[str, int],
    identity_secret: str,
) -> list[dict[str, object]]:
    """Keep actual payment totals/dates private, separate from legacy rights.

    Orders without a stable transaction ID cannot prove an additional payment
    and never contribute to the cumulative amount. Relationship update_time
    is deliberately not a payment timestamp.
    """
    by_key = {item["key"]: item for item in accounts}
    result = []
    seen: dict[str, tuple[str, Decimal, str | None]] = {}
    for user_id, rows in rows_by_user.items():
        key = account_key(user_id, identity_secret)
        account = by_key.get(key)
        if account is None:
            continue
        total_cents = 0
        dates = []
        tiers = set()
        for row in rows:
            plans = row.get("sponsor_plans")
            for plan in [*(plans if isinstance(plans, list) else []), row.get("current_plan")]:
                if isinstance(plan, dict) and (tier := plan_tiers.get(plan.get("plan_id"))) is not None:
                    tiers.add(tier)
        for order in orders_by_user.get(user_id, []):
            amount = _decimal(order.get("total_amount"))
            if amount is None or amount <= 0:
                continue
            cents = amount * 100
            if cents != cents.to_integral_value():
                raise ValueError("Afdian payment amount must have at most two decimal places")
            timestamp = _int(order.get("pay_time")) or _int(order.get("create_time"))
            if timestamp is not None and timestamp > 0:
                dates.append(timestamp)
            plan_id = _non_empty_string(order.get("plan_id"))
            if plan_id in plan_tiers:
                tiers.add(plan_tiers[plan_id])
            transaction = _non_empty_string(order.get("out_trade_no"))
            if transaction is None:
                continue
            signature = (user_id, amount, plan_id)
            if transaction in seen:
                if seen[transaction] != signature:
                    raise ValueError("Conflicting Afdian records share a transaction ID")
                continue
            seen[transaction] = signature
            total_cents += int(cents)
        dates.extend(timestamp for row in rows
                     if (timestamp := _int(row.get("last_pay_time"))) is not None and timestamp > 0)
        result.append({
            "accountKey": key,
            "lastSupportedAt": max(dates, default=account["firstSupportedAt"]),
            "totalPaidCents": total_cents,
            "highestMonthlyTier": max(tiers, default=0),
        })
    return result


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
        elif record["acknowledgement"] == "collective":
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
            record["acknowledgement"] == "collective" and record["kind"] == "monthly"
            for record in records_by_user.values()
        ),
        "published_collective_accounts": sum(
            record["acknowledgement"] == "collective" for record in records_by_user.values()
        ),
        "published_love_accounts_recovered_from_orders": love_order_fallback_count,
    }


def build_sponsor_source(
    sponsor_rows: list[dict[str, object]],
    order_rows: list[dict[str, object]],
    config: SyncConfig,
    *,
    now: datetime,
    identity_secret: str,
    previous_state: object | None = None,
    one_time_public_user_ids: frozenset[str] = frozenset(),
    hidden_user_ids: frozenset[str] = frozenset(),
    visible_user_ids: frozenset[str] = frozenset(),
    diagnose_love: bool = False,
) -> SyncResult:
    if now.tzinfo is None:
        raise ValueError("now must be timezone-aware")
    if not identity_secret:
        raise ValueError("A stable sponsor identity secret is required")
    now = now.astimezone(SHANGHAI)
    previous_accounts = (
        verify_state(previous_state, identity_secret) if previous_state is not None else None
    )
    previous_by_key = {item["key"]: item for item in previous_accounts or []}
    rows_by_user: dict[str, list[dict[str, object]]] = {}
    plan_tiers = dict(config.plan_tiers)
    unknown_plan_ids: set[str] = set()
    for row in sponsor_rows:
        user = row.get("user")
        user_id = _non_empty_string(user.get("user_id")) if isinstance(user, dict) else None
        if user_id is None:
            continue
        rows_by_user.setdefault(user_id, []).append(row)
        plans = row.get("sponsor_plans")
        for plan in [*(plans if isinstance(plans, list) else []), row.get("current_plan")]:
            tier, _ = _tier_for_plan(plan, config, unknown_plan_ids)
            if tier is not None and isinstance(plan, dict):
                plan_id = _non_empty_string(plan.get("plan_id"))
                if plan_id:
                    plan_tiers[plan_id] = tier

    orders_by_user: dict[str, list[dict[str, object]]] = {}
    love_orders_by_user: Counter[str] = Counter()
    for order in order_rows:
        user_id = _non_empty_string(order.get("user_id"))
        if (
            user_id is None or not _valid_order(order)
            or _int(order.get("product_type")) != 0
        ):
            continue
        orders_by_user.setdefault(user_id, []).append(order)
        plan_id = _non_empty_string(order.get("plan_id"))
        if plan_id and plan_id not in plan_tiers:
            unknown_plan_ids.add(plan_id)
        if plan_id and plan_tiers.get(plan_id) == LOVE_TIER:
            love_orders_by_user[user_id] += 1
        # Some API responses include an account object only on an order. Use
        # that account nickname, never an order remark, if the sponsor row is absent.
        user = order.get("user")
        if user_id not in rows_by_user and isinstance(user, dict):
            if _non_empty_string(user.get("user_id")) == user_id:
                rows_by_user[user_id] = [{"user": user}]

    records_by_user: dict[str, dict[str, object]] = {}
    skipped_by_user: dict[str, str] = {}
    revealed_keys = {account_key(user_id, identity_secret) for user_id in visible_user_ids}
    revoked_keys = (
        set(previous_state["hiddenAccountKeys"]) - revealed_keys
        if previous_state is not None else set()
    ) | {account_key(user_id, identity_secret) for user_id in hidden_user_ids}
    remembered_accounts = dict(previous_by_key)
    skipped_without_name = 0
    love_order_fallback_count = 0
    for user_id, account_rows in rows_by_user.items():
        key = account_key(user_id, identity_secret)
        previous = previous_by_key.get(key)
        recognized_plans: list[tuple[int, int | None]] = []
        for row in account_rows:
            plans = row.get("sponsor_plans")
            for plan in [*(plans if isinstance(plans, list) else []), row.get("current_plan")]:
                tier, _ = _tier_for_plan(plan, config, unknown_plan_ids)
                if tier is not None and isinstance(plan, dict):
                    recognized_plans.append((tier, _int(plan.get("expire_time"))))
        successful_orders = orders_by_user.get(user_id, [])
        ordered_tiers = {
            plan_tiers[plan_id]
            for order in successful_orders
            if (plan_id := _non_empty_string(order.get("plan_id"))) in plan_tiers
        }
        monthly_tiers = {tier for tier, _ in recognized_plans} | ordered_tiers
        consented = bool(monthly_tiers or previous or user_id in one_time_public_user_ids)
        one_time_amounts = [
            amount for order in successful_orders
            if not _non_empty_string(order.get("plan_id"))
            and (amount := _decimal(order.get("total_amount"))) is not None
            and amount > 0 and consented
        ]
        if not (monthly_tiers or one_time_amounts or previous):
            skipped_by_user[user_id] = "no_recognized_plan"
            continue

        # Combine all rows by account, including historical plans. A later small
        # contribution never replaces earned individual or bold acknowledgement.
        individual = (
            any(tier > LOVE_TIER for tier in monthly_tiers)
            or any(amount > config.collective_one_time_maximum for amount in one_time_amounts)
            or (previous is not None and previous["acknowledgement"] == "individual")
        )
        bold = (
            any(tier >= 80 for tier in monthly_tiers)
            or (previous is not None and previous["emphasis"] == "bold")
        )
        active_tiers = {
            tier for tier, expire in recognized_plans
            if expire is not None and expire > now.timestamp()
        }
        active = bool(active_tiers)
        pinned = any(tier >= 200 for tier in active_tiers)
        sponsor = max(
            enumerate(account_rows),
            key=lambda pair: (
                _int(pair[1].get("update_time")) or _int(pair[1].get("last_pay_time")) or 0,
                pair[0],
            ),
        )[1]
        user = sponsor["user"]
        original_name = _account_nickname(user.get("name"))
        if config.profiles.get(original_name, {}).get("hidden") is True:
            revoked_keys.add(key)
        hidden = key in revoked_keys
        if original_name is None and not hidden:
            skipped_without_name += 1
            skipped_by_user[user_id] = "no_valid_nickname"
            continue

        starts = [
            timestamp for row in account_rows
            if (timestamp := _int(row.get("first_pay_time"))) is not None and timestamp > 0
        ]
        starts.extend(
            timestamp for order in successful_orders
            if (timestamp := (_int(order.get("pay_time")) or _int(order.get("create_time")))) is not None and timestamp > 0
        )
        if previous is not None:
            starts.append(previous["firstSupportedAt"])
        if not starts:
            # Account/relationship creation is only a fallback; it must never
            # replace a known first payment when ordering acknowledgements.
            starts = [
                timestamp for row in account_rows
                for field in ("create_time", "last_pay_time")
                if (timestamp := _int(row.get(field))) is not None and timestamp > 0
            ]
        if not starts:
            skipped_by_user[user_id] = "missing_dates"
            continue
        # Promotion images, links and manual nickname substitutions are no longer
        # part of acknowledgements. Public names always follow the account.
        record = {
            "accountKey": key,
            "name": original_name,
            "acknowledgement": "individual" if individual else "collective",
            "emphasis": "bold" if bold else "normal",
            "placement": "pinned" if pinned else "regular",
            "status": "active" if active else "historical",
            "kind": "monthly" if monthly_tiers or (previous and previous["kind"] == "monthly") else "oneTime",
            "firstSupportedAt": min(starts),
        }
        remembered_accounts[key] = {"key": key, **{
            field: record[field] for field in (
                "name", "acknowledgement", "emphasis", "firstSupportedAt", "kind"
            )
        }}
        if hidden:
            skipped_by_user[user_id] = "hidden"
            continue
        records_by_user[user_id] = record
        if not recognized_plans and user_id in love_orders_by_user and not individual:
            love_order_fallback_count += 1

    records = sorted(
        records_by_user.values(),
        key=lambda record: (record["firstSupportedAt"], record["accountKey"]),
    )
    published_keys = {record["accountKey"] for record in records}
    if any(
        key in revealed_keys and key not in revoked_keys
        and account["name"] is None and key not in published_keys
        for key, account in previous_by_key.items()
    ):
        raise ValueError("Cannot restore a hidden account without a current API nickname; synchronization stopped")
    accounts = [
        {"key": record["accountKey"], **{
            field: record[field] for field in (
                "name", "acknowledgement", "emphasis", "firstSupportedAt", "kind"
            )
        }} for record in records
    ]
    accounts.extend(
        {**account, "name": None} for key, account in remembered_accounts.items()
        if key in revoked_keys
    )
    payload: dict[str, object] = {
        "schemaVersion": 2,
        "sponsors": records,
        "identityState": sign_state(accounts, identity_secret, hidden_keys=revoked_keys),
        "baselineAccounts": previous_accounts,
        "revokedAccountKeys": sorted(revoked_keys),
        "revealedAccountKeys": sorted(revealed_keys - revoked_keys),
        "recentContributions": _recent_contributions(
            accounts, rows_by_user, orders_by_user, plan_tiers, identity_secret,
        ),
    }
    payload["recentContributionsSignature"] = sign_recent_contributions(payload["recentContributions"], identity_secret)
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
                plan_tiers,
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


def _read_previous_state() -> object | None:
    request = Request(
        f"{SITE_URL}{STATE_FILENAME}?v={time.time_ns()}",
        headers={"Cache-Control": "no-cache", "Accept": "application/json"},
    )
    try:
        with urlopen(request, timeout=20) as response:
            return json.loads(response.read().decode("utf-8"))
    except HTTPError as error:
        error.close()
        if error.code == 404:
            # The first deployment migrates the existing nickname baseline.
            return None
        raise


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
    identity_secret = os.environ.get("AFDIAN_IDENTITY_SECRET", "").strip() or token

    config = load_config()
    one_time_public_user_ids = _env_user_ids("AFDIAN_ONE_TIME_PUBLIC_USER_IDS")
    hidden_user_ids = _env_user_ids("AFDIAN_HIDDEN_USER_IDS")
    visible_user_ids = _env_user_ids("AFDIAN_VISIBLE_USER_IDS")
    now = datetime.fromisoformat(args.as_of) if args.as_of else datetime.now(SHANGHAI)
    if now.tzinfo is None:
        now = now.replace(tzinfo=SHANGHAI)

    client = AfdianClient(user_id, token)
    client.ping()
    sponsor_rows = client.query_all("query-sponsor")
    order_rows = client.query_all("query-order")
    previous_envelope = None if args.diagnose_love else _read_previous_state()
    result = build_sponsor_source(
        sponsor_rows,
        order_rows,
        config,
        now=now,
        identity_secret=identity_secret,
        previous_state=None if previous_envelope is None else open_state(previous_envelope, identity_secret),
        one_time_public_user_ids=one_time_public_user_ids,
        hidden_user_ids=hidden_user_ids,
        visible_user_ids=visible_user_ids,
        diagnose_love=args.diagnose_love,
    )
    if args.diagnose_love:
        print("Love tier reconciliation: " + json.dumps(result.love_diagnostics))
        return

    result.payload["publishedIdentityState"] = seal_state(
        result.payload["identityState"], identity_secret, previous_envelope=previous_envelope,
    )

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
