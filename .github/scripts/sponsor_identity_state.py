"""Signed acknowledgement history without publishing Afdian account IDs.

The public catalog contains only names and display attributes. The separate
history uses purpose-bound HMACs to recognize an account and AES-GCM encryption
before publication. No account identifiers or payment dates are exposed. The
inner signature also protects the normalized, private synchronization source.
"""

from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import re
from typing import Iterable

from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM

STATE_FILENAME = "sponsor-sync-state.json"
_ENCRYPTION_AAD = b"VeneraNext/sponsor-state/encryption/v2"
_KEY_PATTERN = re.compile(r"^[0-9a-f]{64}$")
_FIELDS = {"key", "name", "acknowledgement", "emphasis", "firstSupportedAt", "kind"}


def _canonical(payload: object) -> bytes:
    return json.dumps(
        payload, ensure_ascii=False, sort_keys=True, separators=(",", ":")
    ).encode("utf-8")


def account_key(user_id: str, secret: str) -> str:
    if not user_id or not secret:
        raise ValueError("An account ID and identity secret are required")
    return hmac.new(
        secret.encode("utf-8"),
        b"VeneraNext/sponsor-account/v1\0" + user_id.encode("utf-8"),
        hashlib.sha256,
    ).hexdigest()


def validate_accounts(value: object) -> list[dict[str, object]]:
    if not isinstance(value, list):
        raise ValueError("Sponsor identity state accounts must be a list")
    keys: set[str] = set()
    accounts = []
    for raw in value:
        if not isinstance(raw, dict) or set(raw) != _FIELDS:
            raise ValueError("Invalid sponsor identity state account fields")
        key, name = raw["key"], raw["name"]
        if not isinstance(key, str) or not _KEY_PATTERN.fullmatch(key) or key in keys:
            raise ValueError("Sponsor identity state keys must be unique HMACs")
        if name is not None and (
            not isinstance(name, str) or not name.strip() or len(name) > 40
            or any(ord(character) < 32 for character in name)
        ):
            raise ValueError("Invalid sponsor identity state nickname")
        if raw["acknowledgement"] not in {"individual", "collective"}:
            raise ValueError("Invalid sponsor identity state acknowledgement")
        if raw["emphasis"] not in {"normal", "bold"}:
            raise ValueError("Invalid sponsor identity state emphasis")
        if raw["acknowledgement"] == "collective" and raw["emphasis"] != "normal":
            raise ValueError("Collective acknowledgements cannot be bold")
        if type(raw["firstSupportedAt"]) is not int or raw["firstSupportedAt"] <= 0:
            raise ValueError("Invalid first sponsorship time")
        if raw["kind"] not in {"monthly", "oneTime"}:
            raise ValueError("Invalid sponsor identity state kind")
        if raw["kind"] == "oneTime" and raw["emphasis"] != "normal":
            raise ValueError("One-time contributions cannot grant bold emphasis")
        keys.add(key)
        accounts.append(dict(raw))
    return accounts


def validate_keys(value: object) -> list[str]:
    if not isinstance(value, list) or any(
        not isinstance(key, str) or not _KEY_PATTERN.fullmatch(key) for key in value
    ) or len(set(value)) != len(value):
        raise ValueError("Hidden sponsor identities must be unique HMACs")
    return sorted(value)


def sign_state(
    accounts: Iterable[dict[str, object]], secret: str, *, hidden_keys: Iterable[str] = (),
) -> dict[str, object]:
    if not secret:
        raise ValueError("A sponsor identity secret is required")
    validated = validate_accounts(list(accounts))
    validated.sort(key=lambda item: (item["firstSupportedAt"], item["key"]))
    hidden = validate_keys(list(hidden_keys))
    if any((item["name"] is None) != (item["key"] in hidden) for item in validated):
        raise ValueError("Hidden sponsor state must omit the nickname")
    payload: dict[str, object] = {
        "schemaVersion": 1, "accounts": validated, "hiddenAccountKeys": hidden,
    }
    payload["signature"] = hmac.new(
        secret.encode("utf-8"),
        b"VeneraNext/sponsor-state/v1\0" + _canonical(payload),
        hashlib.sha256,
    ).hexdigest()
    return payload


def verify_state(payload: object, secret: str) -> list[dict[str, object]]:
    if (
        not isinstance(payload, dict)
        or set(payload) != {"schemaVersion", "accounts", "hiddenAccountKeys", "signature"}
        or payload["schemaVersion"] != 1
    ):
        raise ValueError("Invalid sponsor identity state schema")
    accounts = validate_accounts(payload["accounts"])
    signature = payload["signature"]
    if not isinstance(signature, str) or not _KEY_PATTERN.fullmatch(signature):
        raise ValueError("Invalid sponsor identity state signature")
    expected = sign_state(
        accounts, secret, hidden_keys=validate_keys(payload["hiddenAccountKeys"])
    )["signature"]
    if not hmac.compare_digest(signature, expected):
        raise ValueError(
            "Sponsor identity state signature does not match. Check the stable "
            "AFDIAN_IDENTITY_SECRET before resetting or publishing the state."
        )
    return accounts


def _encryption_key(secret: str) -> bytes:
    if not secret:
        raise ValueError("A sponsor identity secret is required")
    return hmac.new(
        secret.encode("utf-8"), b"VeneraNext/sponsor-state/key/v2", hashlib.sha256,
    ).digest()


def open_state(envelope: object, secret: str) -> dict[str, object]:
    if (
        not isinstance(envelope, dict)
        or set(envelope) != {"schemaVersion", "algorithm", "ciphertext"}
        or envelope["schemaVersion"] != 2
        or envelope["algorithm"] != "AES-256-GCM"
        or not isinstance(envelope["ciphertext"], str)
    ):
        raise ValueError("Invalid encrypted sponsor identity state")
    try:
        encrypted = base64.b64decode(envelope["ciphertext"], altchars=b"-_", validate=True)
        if len(encrypted) < 28:
            raise ValueError("Encrypted sponsor identity state is truncated")
        plaintext = AESGCM(_encryption_key(secret)).decrypt(
            encrypted[:12], encrypted[12:], _ENCRYPTION_AAD,
        )
        payload = json.loads(plaintext.decode("utf-8"))
    except (InvalidTag, UnicodeError, ValueError) as error:
        raise ValueError(
            "Encrypted sponsor identity state authentication failed. Check the "
            "stable AFDIAN_IDENTITY_SECRET before resetting or publishing the state."
        ) from error
    verify_state(payload, secret)
    return payload


def seal_state(
    payload: dict[str, object], secret: str, *, previous_envelope: object | None = None,
) -> dict[str, object]:
    verify_state(payload, secret)
    if previous_envelope is not None:
        previous = open_state(previous_envelope, secret)
        if previous == payload:
            # Reuse identical ciphertext. Random nonces must not cause daily
            # deployments when names, rights and ordering have not changed.
            return dict(previous_envelope)
    nonce = os.urandom(12)
    encrypted = AESGCM(_encryption_key(secret)).encrypt(nonce, _canonical(payload), _ENCRYPTION_AAD)
    return {
        "schemaVersion": 2,
        "algorithm": "AES-256-GCM",
        "ciphertext": base64.urlsafe_b64encode(nonce + encrypted).decode("ascii"),
    }
