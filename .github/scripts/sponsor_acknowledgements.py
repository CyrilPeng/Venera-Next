"""Merge automatic Afdian and AI-maintained Ko-fi acknowledgements.

Only the final names and presentation attributes are public. The cumulative
amounts, payment dates, account aliases and opt-outs live in encrypted Pages
state; the manual Ko-fi document is supplied through an Actions secret.
"""

from __future__ import annotations

import base64
import copy
import hashlib
import hmac
import json
import os
import re
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

from sponsor_identity_state import account_key

STATE_FILENAME = "acknowledgement-sync-state.json"
_AAD = b"VeneraNext/acknowledgements/state/v1"
_KEY = re.compile(r"^[0-9a-f]{64}$")
_CONTRIBUTION_FIELDS = {
    "source", "firstSupportedAt", "lastSupportedAt", "totalPaidCents", "highestMonthlyTier",
    "hiddenChoice",
}
_RECORD_FIELDS = {"name", "acknowledgement", "emphasis", "hidden", "contributions"}
_MANUAL_FIELDS = {
    "id", "name", "visible", "acknowledgement", "emphasis", "firstSupportedAt",
    "lastSupportedAt", "totalPaidCny", "highestMonthlyTierCny",
}


def _canonical(value: object) -> bytes:
    return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def sign_recent_contributions(recent: object, secret: str) -> str:
    if not secret:
        raise ValueError("A stable contribution identity secret is required")
    return hmac.new(secret.encode("utf-8"), _AAD + b"/source\0" + _canonical(recent), hashlib.sha256).hexdigest()


def verify_recent_contributions(recent: object, signature: object, secret: str) -> None:
    if (not isinstance(signature, str) or not _KEY.fullmatch(signature)
            or not hmac.compare_digest(signature, sign_recent_contributions(recent, secret))):
        raise ValueError("Recent contribution source signature does not match")


def _name(value: object) -> str:
    if not isinstance(value, str) or not value.strip() or len(value.strip()) > 40:
        raise ValueError("An acknowledgement requires a nickname of 1–40 characters")
    value = value.strip()
    if any(ord(char) < 32 for char in value) or "http://" in value.lower() or "https://" in value.lower():
        raise ValueError("An acknowledgement nickname cannot contain controls or links")
    return value


def _timestamp(value: object) -> int:
    if type(value) is int and value > 0:
        datetime.fromtimestamp(value, timezone.utc)
        return value
    if not isinstance(value, str):
        raise ValueError("Payment dates require an ISO-8601 timestamp with a timezone")
    parsed = datetime.fromisoformat(value)
    if parsed.tzinfo is None or parsed.timestamp() <= 0:
        raise ValueError("Payment dates require an ISO-8601 timestamp with a timezone")
    return int(parsed.timestamp())


def _cents(value: object) -> int:
    if not isinstance(value, str) and type(value) is not int:
        raise ValueError("Confirmed CNY amounts must be decimal strings or integers")
    try:
        amount = Decimal(value)
    except (InvalidOperation, ValueError) as error:
        raise ValueError("Invalid confirmed CNY amount") from error
    if not amount.is_finite() or amount < 0 or amount * 100 != (amount * 100).to_integral_value():
        raise ValueError("Confirmed CNY amounts must be non-negative with at most two decimals")
    return int(amount * 100)


def _iso(timestamp: int) -> str:
    return datetime.fromtimestamp(timestamp, timezone.utc).isoformat().replace("+00:00", "Z")


def _validate_state(state: object) -> dict:
    fields = {"schemaVersion", "records", "aliases", "updatedAt", "sourceUpdates", "sourceRevisions"}
    if not isinstance(state, dict) or set(state) != fields or state["schemaVersion"] != 1:
        raise ValueError("Invalid acknowledgement state schema")
    if not isinstance(state["records"], dict) or not isinstance(state["aliases"], dict):
        raise ValueError("Invalid acknowledgement identities")
    _timestamp(state["updatedAt"])
    for field in ("sourceUpdates", "sourceRevisions"):
        if not isinstance(state[field], dict) or set(state[field]) - {"afdian", "kofi"}:
            raise ValueError("Invalid acknowledgement source metadata")
    for value in state["sourceUpdates"].values():
        _timestamp(value)
    for value in state["sourceRevisions"].values():
        if not isinstance(value, str) or not _KEY.fullmatch(value):
            raise ValueError("Invalid acknowledgement source revision")
    all_contributions = set()
    for key, record in state["records"].items():
        if not _KEY.fullmatch(key) or not isinstance(record, dict) or set(record) != _RECORD_FIELDS:
            raise ValueError("Invalid acknowledgement record")
        if type(record["hidden"]) is not bool or (record["name"] is None) != record["hidden"]:
            raise ValueError("Hidden acknowledgement records must omit the nickname")
        if record["name"] is not None:
            _name(record["name"])
        if record["acknowledgement"] not in {"individual", "collective"} or record["emphasis"] not in {"normal", "bold"}:
            raise ValueError("Invalid acknowledgement rights")
        if not isinstance(record["contributions"], dict) or not record["contributions"]:
            raise ValueError("Acknowledgements require contribution records")
        for identity, contribution in record["contributions"].items():
            if not _KEY.fullmatch(identity) or identity in all_contributions:
                raise ValueError("A contribution identity must occur only once")
            all_contributions.add(identity)
            if not isinstance(contribution, dict) or set(contribution) != _CONTRIBUTION_FIELDS:
                raise ValueError("Invalid private contribution fields")
            if contribution["source"] not in {"afdian", "kofi"}:
                raise ValueError("Invalid contribution source")
            if type(contribution["hiddenChoice"]) is not bool:
                raise ValueError("Invalid contribution visibility choice")
            first, last = _timestamp(contribution["firstSupportedAt"]), _timestamp(contribution["lastSupportedAt"])
            if first > last:
                raise ValueError("Latest payment cannot precede the first payment")
            for field in ("totalPaidCents", "highestMonthlyTier"):
                if type(contribution[field]) is not int or contribution[field] < 0:
                    raise ValueError("Invalid private contribution amount")
            if state["aliases"].get(identity) != key:
                raise ValueError("Contribution identity and alias disagree")
        if record["hidden"] != any(item["hiddenChoice"] for item in record["contributions"].values()):
            raise ValueError("Combined visibility and contribution choices disagree")
    if set(state["aliases"]) != all_contributions:
        raise ValueError("Acknowledgement alias has no contribution record")
    return state


def _encryption_key(secret: str) -> bytes:
    if not secret:
        raise ValueError("A stable acknowledgement identity secret is required")
    return hmac.new(secret.encode("utf-8"), _AAD + b"/key", hashlib.sha256).digest()


def open_acknowledgement_state(envelope: object, secret: str) -> dict:
    if (not isinstance(envelope, dict) or set(envelope) != {"schemaVersion", "algorithm", "ciphertext"}
            or envelope["schemaVersion"] != 1 or envelope["algorithm"] != "AES-256-GCM"):
        raise ValueError("Invalid encrypted acknowledgement state")
    try:
        encrypted = base64.b64decode(envelope["ciphertext"], altchars=b"-_", validate=True)
        if len(encrypted) < 28:
            raise ValueError("Truncated acknowledgement state")
        plaintext = AESGCM(_encryption_key(secret)).decrypt(encrypted[:12], encrypted[12:], _AAD)
        return _validate_state(json.loads(plaintext.decode("utf-8")))
    except (InvalidTag, ValueError, TypeError, UnicodeError) as error:
        raise ValueError("Acknowledgement state authentication failed; do not reset the identity secret") from error


def _seal_state(state: dict, secret: str, previous_envelope: object | None) -> dict:
    _validate_state(state)
    if previous_envelope is not None and open_acknowledgement_state(previous_envelope, secret) == state:
        return dict(previous_envelope)
    nonce = os.urandom(12)
    encrypted = AESGCM(_encryption_key(secret)).encrypt(nonce, _canonical(state), _AAD)
    return {"schemaVersion": 1, "algorithm": "AES-256-GCM",
            "ciphertext": base64.urlsafe_b64encode(nonce + encrypted).decode("ascii")}


def parse_kofi_document(value: object, secret: str) -> tuple[list[dict], str]:
    if not isinstance(value, dict) or set(value) != {"schemaVersion", "updatedAt", "sponsors"} or value["schemaVersion"] != 1:
        raise ValueError("Ko-fi document must contain schemaVersion, updatedAt and sponsors")
    updated_at = _iso(_timestamp(value["updatedAt"]))
    if not isinstance(value["sponsors"], list):
        raise ValueError("Ko-fi sponsors must be a list")
    identities = set()
    rows = []
    for raw in value["sponsors"]:
        if not isinstance(raw, dict) or not _MANUAL_FIELDS <= set(raw) or set(raw) - _MANUAL_FIELDS - {"afdianUserId", "restoreVisibility"}:
            raise ValueError("Invalid Ko-fi document fields")
        identifier = raw["id"]
        if not isinstance(identifier, str) or not identifier.strip() or len(identifier) > 120:
            raise ValueError("Ko-fi requires a stable, non-empty internal ID")
        identifier = identifier.strip()
        identity = account_key("kofi\0" + identifier, secret)
        if identity in identities:
            raise ValueError("Duplicate Ko-fi internal ID")
        identities.add(identity)
        target = raw.get("afdianUserId")
        if target is not None and (not isinstance(target, str) or not target.strip()):
            raise ValueError("A cross-platform association requires an explicit Afdian user ID")
        if target is not None:
            target = target.strip()
        if type(raw["visible"]) is not bool or type(raw.get("restoreVisibility", False)) is not bool:
            raise ValueError("Ko-fi visibility choices must be booleans")
        name = _name(raw["name"]) if raw["visible"] else None
        if not raw["visible"] and raw["name"] is not None:
            raise ValueError("Hidden Ko-fi entries must set name to null")
        if raw["acknowledgement"] not in {"individual", "collective"} or raw["emphasis"] not in {"normal", "bold"}:
            raise ValueError("Invalid Ko-fi acknowledgement rights")
        if raw["acknowledgement"] == "collective" and raw["emphasis"] != "normal":
            raise ValueError("Collective Ko-fi names use normal emphasis")
        first, last = _timestamp(raw["firstSupportedAt"]), _timestamp(raw["lastSupportedAt"])
        if last < first or last > _timestamp(updated_at):
            raise ValueError("Ko-fi payment dates must precede the document update and follow the first payment")
        rows.append({
            "identity": identity, "target": account_key(target, secret) if target else None,
            "name": name, "visible": raw["visible"], "restoreVisibility": raw.get("restoreVisibility", False),
            "acknowledgement": raw["acknowledgement"], "emphasis": raw["emphasis"],
            "contribution": {"source": "kofi", "firstSupportedAt": first, "lastSupportedAt": last,
                             "totalPaidCents": _cents(raw["totalPaidCny"]),
                             "highestMonthlyTier": _cents(raw["highestMonthlyTierCny"]),
                             "hiddenChoice": not raw["visible"]},
        })
    return sorted(rows, key=lambda row: row["identity"]), updated_at


def build_acknowledgements(
    accounts: list[dict], recent: list[dict], *, secret: str, now: datetime,
    kofi_document: object | None = None, previous_envelope: object | None = None,
    revoked_keys: tuple[str, ...] = (), revealed_keys: tuple[str, ...] = (),
    allow_correction: bool = False,
) -> tuple[dict, dict]:
    if now.tzinfo is None:
        raise ValueError("Acknowledgement synchronization time must have a timezone")
    instant = _iso(int(now.timestamp()))
    previous = open_acknowledgement_state(previous_envelope, secret) if previous_envelope is not None else None
    state = copy.deepcopy(previous) if previous else {
        "schemaVersion": 1, "records": {}, "aliases": {}, "updatedAt": instant,
        "sourceUpdates": {}, "sourceRevisions": {},
    }
    records, aliases = state["records"], state["aliases"]
    withdrawn = set(revoked_keys)

    def locate(identity: str, target: str | None = None) -> tuple[str, dict]:
        previous_key = aliases.get(identity, identity)
        key = target or previous_key
        if key not in records:
            records[key] = {"name": None, "hidden": True, "acknowledgement": "collective",
                            "emphasis": "normal", "contributions": {}}
        if previous_key != key and previous_key in records:
            if any(item["source"] == "afdian" for item in records[previous_key]["contributions"].values()):
                raise ValueError("An existing cross-platform association cannot be reassigned automatically")
            old = records.pop(previous_key)
            record = records[key]
            if not record["contributions"]:
                record["name"], record["hidden"] = old["name"], old["hidden"]
            record["hidden"] = record["hidden"] or old["hidden"]
            if old["acknowledgement"] == "individual":
                record["acknowledgement"] = "individual"
            if old["emphasis"] == "bold":
                record["emphasis"] = "bold"
            for alias, contribution in old["contributions"].items():
                records[key]["contributions"][alias] = contribution
                aliases[alias] = key
        aliases[identity] = key
        return key, records[key]

    def contribute(record: dict, identity: str, contribution: dict) -> None:
        old = record["contributions"].get(identity)
        if old is not None:
            if contribution["totalPaidCents"] < old["totalPaidCents"] and not allow_correction:
                raise ValueError("A cumulative contribution decreased; review a preview before allowing correction")
            contribution["firstSupportedAt"] = min(old["firstSupportedAt"], contribution["firstSupportedAt"])
            contribution["lastSupportedAt"] = max(old["lastSupportedAt"], contribution["lastSupportedAt"])
            contribution["highestMonthlyTier"] = max(old["highestMonthlyTier"], contribution["highestMonthlyTier"])
        record["contributions"][identity] = contribution

    recent_by_key = {}
    for item in recent:
        if (not isinstance(item, dict) or set(item) != {"accountKey", "lastSupportedAt", "totalPaidCents", "highestMonthlyTier"}
                or item["accountKey"] in recent_by_key):
            raise ValueError("Invalid recent contribution data")
        recent_by_key[item["accountKey"]] = item
    for account in accounts:
        identity = account["key"]
        key, record = locate(identity)
        stats = recent_by_key.get(identity, {})
        old_contribution = record["contributions"].get(identity, {})
        first = account["firstSupportedAt"]
        contribute(record, identity, {
            "source": "afdian", "firstSupportedAt": first,
            "lastSupportedAt": max(first, stats.get("lastSupportedAt", old_contribution.get("lastSupportedAt", first))),
            "totalPaidCents": stats.get("totalPaidCents", old_contribution.get("totalPaidCents", 0)),
            "highestMonthlyTier": stats["highestMonthlyTier"] * 100 if stats else old_contribution.get("highestMonthlyTier", 0),
            "hiddenChoice": identity in revoked_keys or account["name"] is None,
        })
        if account["acknowledgement"] == "individual":
            record["acknowledgement"] = "individual"
        if account["emphasis"] == "bold":
            record["emphasis"] = "bold"
        record["hidden"] = any(item["hiddenChoice"] for item in record["contributions"].values())
        if identity in revoked_keys or account["name"] is None:
            withdrawn.add(identity)
            record["hidden"], record["name"] = True, None
        if not record["hidden"]:
            record["name"] = _name(account["name"])

    afdian_revision = hashlib.sha256(_canonical({
        "accounts": sorted(accounts, key=lambda item: item["key"]),
        "recent": sorted(recent, key=lambda item: item["accountKey"]),
        "revoked": sorted(revoked_keys), "revealed": sorted(revealed_keys),
    })).hexdigest()
    if state["sourceRevisions"].get("afdian") != afdian_revision:
        state["sourceRevisions"]["afdian"] = afdian_revision
        state["sourceUpdates"]["afdian"] = instant
    if kofi_document is not None:
        rows, updated_at = parse_kofi_document(kofi_document, secret)
        if _timestamp(updated_at) > now.timestamp() + 300:
            raise ValueError("Ko-fi document update time cannot be in the future")
        revision = hashlib.sha256(_canonical(rows)).hexdigest()
        previous_update = state["sourceUpdates"].get("kofi")
        if (previous_update is not None and _timestamp(updated_at) < _timestamp(previous_update)
                and revision != state["sourceRevisions"].get("kofi")):
            raise ValueError("An older Ko-fi document cannot overwrite the confirmed list")
        for row in rows:
            identity = row["identity"]
            key, record = locate(identity, row["target"])
            old_latest = max((item["lastSupportedAt"] for item in record["contributions"].values()), default=0)
            previous_choice = record["contributions"].get(identity, {}).get("hiddenChoice", False)
            row["contribution"]["hiddenChoice"] = (
                not row["visible"] or (previous_choice and not row["restoreVisibility"])
            )
            contribute(record, identity, row["contribution"])
            if row["acknowledgement"] == "individual" or row["contribution"]["highestMonthlyTier"] > 1000:
                record["acknowledgement"] = "individual"
            if row["emphasis"] == "bold" or row["contribution"]["highestMonthlyTier"] >= 8000:
                record["emphasis"] = "bold"
            record["hidden"] = any(item["hiddenChoice"] for item in record["contributions"].values())
            if not row["visible"]:
                withdrawn.add(identity)
                record["hidden"], record["name"] = True, None
            if not record["hidden"] and (row["contribution"]["lastSupportedAt"] >= old_latest or record["name"] is None):
                record["name"] = row["name"]
        if state["sourceRevisions"].get("kofi") != revision:
            state["sourceRevisions"]["kofi"] = revision
            state["sourceUpdates"]["kofi"] = updated_at

    for identity in withdrawn:
        if identity in aliases:
            records[aliases[identity]]["contributions"][identity]["hiddenChoice"] = True
    for record in records.values():
        record["hidden"] = any(item["hiddenChoice"] for item in record["contributions"].values())
        if record["hidden"]:
            record["name"] = None
    if previous is not None:
        comparison = {key: value for key, value in state.items() if key != "updatedAt"}
        if comparison != {key: value for key, value in previous.items() if key != "updatedAt"}:
            state["updatedAt"] = instant
    _validate_state(state)
    return render_acknowledgement_catalog(state), _seal_state(state, secret, previous_envelope)


def render_acknowledgement_catalog(state: dict) -> dict:
    _validate_state(state)
    individual, collective = [], []
    for key, record in state["records"].items():
        if record["hidden"]:
            continue
        payments = record["contributions"].values()
        pinned = (sum(item["totalPaidCents"] for item in payments) >= 20000
                  or any(item["highestMonthlyTier"] >= 20000 for item in payments))
        is_individual = record["acknowledgement"] == "individual" or pinned
        item = {"name": record["name"], "emphasis": "bold" if pinned or record["emphasis"] == "bold" else "normal",
                "placement": "pinned" if pinned else "regular"}
        order = (not pinned, -max(item["lastSupportedAt"] for item in payments), key)
        (individual if is_individual else collective).append((order, item))
    return {
        "schemaVersion": 4, "updatedAt": state["updatedAt"], "sourceUpdates": state["sourceUpdates"],
        "sections": {"individual": [item for _, item in sorted(individual)],
                     "collective": [item for _, item in sorted(collective)]},
    }


def hidden_identity_keys(state: dict) -> set[str]:
    _validate_state(state)
    return {identity for identity, target in state["aliases"].items() if state["records"][target]["hidden"]}
