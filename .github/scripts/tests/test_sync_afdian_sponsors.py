import base64
import json
import sys
import unittest
from contextlib import redirect_stdout
from datetime import datetime
from decimal import Decimal
from io import StringIO
from pathlib import Path
from unittest.mock import call, patch

SCRIPT_DIR = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(SCRIPT_DIR))

import generate_sponsors  # noqa: E402
import sync_afdian_sponsors as afdian  # noqa: E402
import sponsor_identity_state as identities  # noqa: E402

IDENTITY_SECRET = "unit-test-identity-secret"


def _sync(*args, **kwargs) -> afdian.SyncResult:
    kwargs.setdefault("identity_secret", IDENTITY_SECRET)
    return afdian.build_sponsor_source(*args, **kwargs)


def _timestamp(value: str) -> int:
    return int(
        datetime.fromisoformat(value).replace(tzinfo=afdian.SHANGHAI).timestamp()
    )


def _config(**overrides) -> afdian.SyncConfig:
    values = {
        "collective_one_time_maximum": Decimal("10"),
        "plan_tiers": {"p10": 10, "p30": 30, "p80": 80, "p200": 200},
        "profiles": {},
    }
    values.update(overrides)
    return afdian.SyncConfig(**values)


def _plan(plan_id: str, price: int, expire: str) -> dict:
    return {
        "plan_id": plan_id,
        "name": f"Tier {price}",
        "price": f"{price}.00",
        "pay_month": 1,
        "expire_time": _timestamp(expire),
    }


def _sponsor(
    user_id: str,
    *,
    name: str = "Sponsor",
    started: str,
    current_plan: dict | None = None,
    plans: list[dict] | None = None,
) -> dict:
    return {
        "user": {"user_id": user_id, "name": name},
        "first_pay_time": _timestamp(started),
        "last_pay_time": _timestamp(started),
        "current_plan": current_plan or {"name": ""},
        "sponsor_plans": plans or [],
    }


def _order(
    user_id: str,
    remark: str = "",
    *,
    plan_id: str = "",
    amount: str = "30.00",
    status: int = 2,
    product_type: int = 0,
) -> dict:
    return {
        "user_id": user_id,
        "plan_id": plan_id,
        "total_amount": amount,
        "product_type": product_type,
        "status": status,
        "remark": remark,
    }


class AfdianSponsorSyncTest(unittest.TestCase):
    def test_signature_matches_official_example(self) -> None:
        payload = afdian.build_signed_payload(
            "abc",
            "123",
            {"a": 333},
            1624339905,
        )

        self.assertEqual(payload["params"], '{"a":333}')
        self.assertEqual(payload["sign"], "a4acc28b81598b7e5d84ebdc3e91710c")

    def test_ping_uses_non_empty_json_params(self) -> None:
        class FakeResponse:
            def __enter__(self):
                return self

            def __exit__(self, *_args):
                return False

            def read(self) -> bytes:
                return b'{"ec":200,"data":{}}'

        captured = []

        def fake_urlopen(request, timeout):
            captured.append((request, timeout))
            return FakeResponse()

        client = afdian.AfdianClient(
            "abc",
            "123",
            clock=lambda: 1624339905,
        )
        with patch.object(afdian, "urlopen", fake_urlopen):
            client.ping()

        self.assertEqual(len(captured), 1)
        payload = json.loads(captured[0][0].data.decode("utf-8"))
        self.assertEqual(payload["params"], '{"a":333}')

    def test_sync_classifies_active_historical_and_one_time_sponsors(self) -> None:
        active_plan = _plan("p200", 200, "2026-08-01T00:00:00")
        recently_expired = _plan("p80", 80, "2026-07-21T00:00:00")
        historical_plan = _plan("p80", 80, "2026-06-01T00:00:00")
        sponsor_rows = [
            _sponsor(
                "active",
                name="Studio",
                started="2025-01-01T00:00:00",
                current_plan=active_plan,
                plans=[active_plan],
            ),
            _sponsor(
                "grace",
                name="  Grace  ",
                started="2025-02-01T00:00:00",
                current_plan=recently_expired,
                plans=[recently_expired],
            ),
            _sponsor(
                "historical",
                name="Past",
                started="2025-03-01T00:00:00",
                plans=[historical_plan],
            ),
            _sponsor("one-time", name="One Time", started="2025-04-01T00:00:00"),
            _sponsor(
                "empty-name",
                name=" ",
                started="2025-05-01T00:00:00",
                current_plan=_plan("p30", 30, "2026-08-01T00:00:00"),
            ),
            _sponsor(
                "love",
                name="Love Supporter",
                started="2025-05-01T00:00:00",
                current_plan=_plan("unmapped-p10", 10, "2026-08-01T00:00:00"),
            ),
            _sponsor(
                "past-love",
                name="Past Love Supporter",
                started="2025-06-01T00:00:00",
                plans=[_plan("p10", 10, "2026-05-01T00:00:00")],
            ),
            _sponsor(
                "downgraded",
                name="Past Higher-tier Supporter",
                started="2025-07-01T00:00:00",
                current_plan=_plan("p10", 10, "2026-08-01T00:00:00"),
                plans=[historical_plan],
            ),
        ]
        order_rows = [
            _order("active", "公开昵称：", plan_id="p200", amount="200.00"),
            _order("one-time", "付款附言", amount="50.00"),
            _order("empty-name", "公开昵称：旧称", plan_id="p30"),
            _order(
                "love",
                "非公开备注",
                plan_id="p10",
                amount="10.00",
            ),
        ]
        config = _config(
            profiles={
                "Studio": {
                    "url": "https://example.com",
                    "image": "https://example.com/logo.png",
                }
            }
        )

        result = _sync(
            sponsor_rows,
            order_rows,
            config,
            now=datetime(2026, 7, 22, 12, tzinfo=afdian.SHANGHAI),
            one_time_public_user_ids=frozenset({"one-time"}),
        )

        records = {record["name"]: record for record in result.payload["sponsors"]}
        self.assertEqual(
            set(records),
            {
                "Studio", "Grace", "Past", "One Time", "Love Supporter",
                "Past Love Supporter", "Past Higher-tier Supporter",
            },
        )
        self.assertEqual(records["Studio"]["status"], "active")
        self.assertEqual(records["Studio"]["emphasis"], "bold")
        self.assertEqual(records["Studio"]["placement"], "pinned")
        self.assertNotIn("url", records["Studio"])
        self.assertNotIn("tier", records["Studio"])
        self.assertEqual(records["Grace"]["status"], "historical")
        self.assertEqual(records["Past"]["status"], "historical")
        self.assertEqual(records["Past"]["emphasis"], "bold")
        self.assertEqual(records["One Time"]["kind"], "oneTime")
        self.assertEqual(records["One Time"]["emphasis"], "normal")
        self.assertEqual(records["Love Supporter"]["acknowledgement"], "collective")
        self.assertEqual(records["Love Supporter"]["status"], "active")
        self.assertEqual(records["Past Love Supporter"]["acknowledgement"], "collective")
        self.assertEqual(records["Past Love Supporter"]["status"], "historical")
        self.assertEqual(records["Past Higher-tier Supporter"]["emphasis"], "bold")
        self.assertEqual(records["Past Higher-tier Supporter"]["status"], "active")
        self.assertEqual(records["Past Higher-tier Supporter"]["placement"], "regular")
        self.assertEqual(result.skipped_without_name, 1)
        self.assertEqual(result.unknown_plan_ids, ())
        generate_sponsors.parse_source(result.payload)

    def test_one_time_acknowledgement_requires_consent_and_successful_order(self) -> None:
        users = {
            "approved": "Supporter",
            "unapproved": "Supporter",
            "unpaid": "Unpaid",
            "small": "Small confirmed contribution",
        }
        result = _sync(
            [
                _sponsor(
                    user_id,
                    name=name,
                    started=f"2026-07-{day:02}T00:00:00",
                    current_plan=(
                        _plan("p10", 10, "2026-08-01T00:00:00")
                        if user_id == "approved"
                        else None
                    ),
                )
                for day, (user_id, name) in enumerate(users.items(), start=1)
            ],
            [
                _order("approved"),
                _order("unapproved", "公开昵称：Other supporter"),
                _order("unpaid", status=1),
                _order("small", amount="10.00"),
            ],
            _config(),
            now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
            one_time_public_user_ids=frozenset({"approved", "unpaid", "small"}),
        )

        records = {item["name"]: item for item in result.payload["sponsors"]}
        self.assertEqual(set(records), {"Supporter", "Small confirmed contribution"})
        self.assertEqual(records["Supporter"]["acknowledgement"], "individual")
        self.assertEqual(records["Supporter"]["status"], "active")
        self.assertEqual(records["Supporter"]["emphasis"], "normal")
        self.assertEqual(records["Small confirmed contribution"]["acknowledgement"], "collective")
        self.assertEqual(records["Small confirmed contribution"]["kind"], "oneTime")

    def test_distinct_accounts_with_the_same_nickname_are_both_published(self) -> None:
        plan = _plan("p30", 30, "2026-08-01T00:00:00")
        first = _sponsor(
            "first", name="小明", started="2026-07-01T00:00:00", current_plan=plan
        )
        second = _sponsor(
            "second", name="小明", started="2026-07-02T00:00:00", current_plan=plan
        )
        result = _sync(
            [first, second, first],
            [],
            _config(),
            now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
        )

        parsed = generate_sponsors.parse_source(result.payload)
        public = json.loads(
            generate_sponsors.render_public_json(generate_sponsors.build_sections(parsed))
        )
        expected_entry = {"name": "小明", "tier": 30, "kind": "monthly"}
        self.assertEqual(public["sections"]["current"], [expected_entry, expected_entry])

    def test_opt_out_follows_the_account_across_nickname_and_plan_changes(self) -> None:
        monthly = _plan("p30", 30, "2026-08-01T00:00:00")
        love = _plan("p10", 10, "2026-08-01T00:00:00")
        past = _plan("p80", 80, "2026-06-01T00:00:00")
        for name, current, history in (
            ("共用昵称", monthly, []),
            ("更名后", love, []),
            ("更名后", None, [past]),
            ("更名后", None, []),
        ):
            with self.subTest(name=name, current=current, history=history):
                start = "2026-05-01T00:00:00"
                result = _sync(
                    [
                        _sponsor("visible-id", name=name, started=start, current_plan=love),
                        _sponsor(
                            "hidden-id", name=name, started=start, current_plan=current,
                            plans=history,
                        ),
                    ],
                    [_order("hidden-id")],
                    _config(),
                    now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
                    one_time_public_user_ids=frozenset({"hidden-id"}),
                    hidden_user_ids=frozenset({"hidden-id"}),
                )
                self.assertEqual(len(result.payload["sponsors"]), 1)
                self.assertEqual(result.payload["sponsors"][0]["name"], name)
                self.assertEqual(result.payload["sponsors"][0]["acknowledgement"], "collective")

    def test_successful_love_order_recovers_acknowledgement_when_plan_is_missing(self) -> None:
        sponsor_names = {
            "paid": "Current nickname",
            "failed": "Failed payment",
            "custom": "Custom amount",
            "other-plan": "Other plan",
            "other-product": "Other product",
            "hidden": "Hidden account",
        }
        result = _sync(
            [
                _sponsor(user_id, name=name, started="2026-05-01T00:00:00")
                for user_id, name in sponsor_names.items()
            ],
            [
                _order("paid", "Private remark", plan_id="p10", amount="10.00"),
                _order("paid", plan_id="p10", amount="8.00"),
                _order("failed", plan_id="p10", amount="10.00", status=1),
                _order("custom", amount="10.00"),
                _order("other-plan", plan_id="p30", amount="10.00"),
                _order("other-product", plan_id="p10", amount="10.00", product_type=1),
                _order("hidden", plan_id="p10", amount="10.00"),
            ],
            _config(),
            now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
            hidden_user_ids=frozenset({"hidden"}),
        )

        records = {item["name"]: item for item in result.payload["sponsors"]}
        self.assertEqual(set(records), {"Current nickname", "Other plan"})
        self.assertEqual(records["Other plan"]["acknowledgement"], "individual")
        record = records["Current nickname"]
        self.assertEqual(record["status"], "historical")
        self.assertEqual(record["acknowledgement"], "collective")
        self.assertEqual(result.love_order_fallback_count, 1)
        parsed = generate_sponsors.parse_source(result.payload)
        public = json.loads(
            generate_sponsors.render_public_json(generate_sponsors.build_sections(parsed))
        )
        self.assertEqual(
            public["sections"]["love"],
            [{"name": "Current nickname", "tier": 10, "kind": "monthly"}],
        )

    def test_love_diagnosis_compares_unique_accounts_without_writing_catalog(self) -> None:
        started = "2026-05-01T00:00:00"
        love = _plan("p10", 10, "2026-08-01T00:00:00")
        sponsors = [
            _sponsor("supporter-a", name="Private name", started=started, current_plan=love),
            _sponsor("supporter-b", started=started, current_plan=love,
                     plans=[_plan("p30", 30, "2026-06-01T00:00:00")]),
            _sponsor("supporter-c", started=started),
            _sponsor("supporter-e", started=started, current_plan=love),
        ]
        orders = [
            _order("supporter-a", "Private remark", plan_id="p10", amount="10.00"),
            _order("supporter-a", plan_id="p10", amount="8.00"),
            _order("supporter-b", plan_id="p10", amount="10.00"),
            _order("supporter-c", plan_id="p10", amount="10.00"),
            _order("supporter-d", plan_id="p10", amount="10.00"),
            _order("supporter-e", plan_id="p10", amount="10.00"),
            _order("supporter-f", plan_id="p10", amount="10.00", status=1),
            _order("supporter-g", plan_id="", amount="10.00"),
            _order("supporter-h", plan_id="p30", amount="10.00"),
        ]
        output = StringIO()
        with (
            patch.object(sys, "argv", ["sync_afdian_sponsors.py", "--diagnose-love",
                                       "--output", "sponsor-source.json",
                                       "--as-of", "2026-07-22T12:00:00+08:00"]),
            patch.dict(afdian.os.environ, {
                "AFDIAN_USER_ID": "test-creator",
                "AFDIAN_API_TOKEN": "test-token",
                "AFDIAN_HIDDEN_USER_IDS": " supporter-e, , supporter-e ",
            }, clear=True),
            patch.object(afdian, "load_config", return_value=_config()),
            patch.object(afdian, "AfdianClient") as client,
            patch.object(Path, "write_text") as write_catalog,
            redirect_stdout(output),
        ):
            client.return_value.query_all.side_effect = [sponsors, orders]
            afdian.main()

        client.return_value.query_all.assert_has_calls([call("query-sponsor"), call("query-order")])
        write_catalog.assert_not_called()
        report = output.getvalue().removeprefix("Love tier reconciliation: ")
        self.assertEqual(json.loads(report), {
            "love_plan_orders": 6,
            "love_plan_accounts": 5,
            "love_plan_account_coverage": {
                "hidden": 1,
                "in_love_list": 2,
                "in_other_lists": 1,
                "missing_from_sponsor_api": 1,
            },
            "custom_paid_ten_yuan_orders": 1,
            "custom_paid_ten_yuan_accounts": 1,
            "other_plan_paid_ten_yuan_orders": 1,
            "published_love_accounts": 2,
            "published_collective_accounts": 2,
            "published_love_accounts_recovered_from_orders": 1,
        })

    def test_price_fallback_recognizes_tiers_without_plan_mapping(self) -> None:
        plan = _plan("unknown-plan", 30, "2026-08-01T00:00:00")
        result = _sync(
            [
                _sponsor(
                    "fallback",
                    started="2025-01-01T00:00:00",
                    current_plan=plan,
                )
            ],
            [],
            _config(plan_tiers={}),
            now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
        )

        self.assertEqual(result.payload["sponsors"][0]["acknowledgement"], "individual")
        self.assertEqual(result.payload["sponsors"][0]["emphasis"], "normal")
        self.assertEqual(result.unknown_plan_ids, ())

    def test_multi_month_plan_uses_monthly_equivalent(self) -> None:
        plan = _plan("quarterly", 90, "2026-10-01T00:00:00")
        plan["pay_month"] = 3
        result = _sync(
            [
                _sponsor(
                    "quarterly",
                    started="2025-01-01T00:00:00",
                    current_plan=plan,
                )
            ],
            [],
            _config(plan_tiers={}),
            now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
        )

        self.assertEqual(result.payload["sponsors"][0]["acknowledgement"], "individual")
        self.assertEqual(result.payload["sponsors"][0]["emphasis"], "normal")
        self.assertEqual(result.payload["sponsors"][0]["placement"], "regular")

    def test_one_time_boundaries_do_not_sum_small_payments_or_grant_monthly_rights(self):
        amounts = ["0.01", "9.99", "10", "10.01", "30", "80", "200", "1000", "0", "-1", "NaN"]
        rows = [
            _sponsor(str(index), name=f"Person {index}", started="2026-01-01T00:00:00")
            for index in range(len(amounts))
        ]
        orders = [_order(str(index), amount=amount) for index, amount in enumerate(amounts)]
        # Repeated small contributions still have collective acknowledgement.
        orders.extend([_order("0", amount="8"), _order("0", amount="8")])
        result = _sync(
            rows, orders, _config(), now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
            one_time_public_user_ids=frozenset(str(index) for index in range(len(amounts))),
        )
        records = {item["name"]: item for item in result.payload["sponsors"]}
        self.assertEqual(set(records), {f"Person {index}" for index in range(8)})
        for index in range(8):
            with self.subTest(amount=amounts[index]):
                record = records[f"Person {index}"]
                self.assertEqual(record["acknowledgement"], "collective" if index < 3 else "individual")
                self.assertEqual(record["emphasis"], "normal")
                self.assertEqual(record["placement"], "regular")
                self.assertEqual(record["status"], "historical")

    def test_prior_rights_and_first_time_survive_rename_and_lower_tier(self):
        now = datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI)
        first = _sync(
            [_sponsor("account", name="Old nickname", started="2025-01-01T12:00:00",
                      current_plan=_plan("p200", 200, "2026-07-23T00:00:00"))],
            [], _config(), now=now,
        )
        renamed = _sync(
            [_sponsor("account", name="New nickname", started="2026-07-01T00:00:00",
                      current_plan=_plan("p10", 10, "2026-08-01T00:00:00"))],
            [_order("account", amount="5")], _config(), now=now,
            previous_state=first.payload["identityState"],
        )
        record = renamed.payload["sponsors"][0]
        self.assertEqual(record["name"], "New nickname")
        self.assertEqual(record["acknowledgement"], "individual")
        self.assertEqual(record["emphasis"], "bold")
        self.assertEqual(record["placement"], "regular")
        self.assertEqual(record["status"], "active")
        self.assertEqual(record["firstSupportedAt"], _timestamp("2025-01-01T12:00:00"))
        expired = _sync(
            [_sponsor("account", name="New nickname", started="2026-07-01T00:00:00")],
            [], _config(), now=datetime(2026, 8, 2, tzinfo=afdian.SHANGHAI),
            previous_state=renamed.payload["identityState"],
        ).payload["sponsors"][0]
        self.assertEqual(expired["status"], "historical")
        self.assertEqual(expired["emphasis"], "bold")
        self.assertEqual(expired["placement"], "regular")

    def test_hidden_choice_and_rights_survive_rename_and_missing_secret(self):
        now = datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI)
        row = _sponsor("account", name="Private nickname", started="2025-01-01T00:00:00",
                       current_plan=_plan("p80", 80, "2026-08-01T00:00:00"))
        hidden = _sync([row], [], _config(), now=now, hidden_user_ids=frozenset({"account"}))
        self.assertEqual(hidden.payload["sponsors"], [])
        self.assertNotIn("Private nickname", json.dumps(hidden.payload["identityState"]))
        self.assertIsNone(hidden.payload["identityState"]["accounts"][0]["name"])
        row["user"]["name"] = "Changed nickname"
        row["current_plan"] = _plan("p10", 10, "2026-08-01T00:00:00")
        still_hidden = _sync(
            [row], [_order("account", amount="5")], _config(), now=now,
            one_time_public_user_ids=frozenset({"account"}),
            previous_state=hidden.payload["identityState"],
        )
        self.assertEqual(still_hidden.payload["sponsors"], [])
        restored = _sync(
            [row], [], _config(), now=now,
            previous_state=still_hidden.payload["identityState"],
            visible_user_ids=frozenset({"account"}),
        )
        self.assertEqual(restored.payload["sponsors"][0]["name"], "Changed nickname")
        self.assertEqual(restored.payload["sponsors"][0]["emphasis"], "bold")
        self.assertEqual(restored.payload["sponsors"][0]["placement"], "regular")

    def test_legacy_profile_hidden_choice_is_migrated_to_account_identity(self):
        now = datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI)
        row = _sponsor("account", name="Hidden old name", started="2025-01-01T00:00:00",
                       current_plan=_plan("p30", 30, "2026-08-01T00:00:00"))
        config = _config(profiles={"Hidden old name": {"hidden": True}})
        hidden = _sync([row], [], config, now=now)
        row["user"]["name"] = "Renamed"
        again = _sync([row], [], config, now=now, previous_state=hidden.payload["identityState"])
        self.assertEqual(again.payload["sponsors"], [])

    def test_expiry_is_exact_and_large_one_time_payment_never_restores_pin(self):
        expires = "2026-07-22T12:00:00"
        row = _sponsor("account", name="Supporter", started="2025-01-01T00:00:00",
                       current_plan=_plan("p200", 200, expires))
        result = _sync(
            [row], [_order("account", amount="500")], _config(),
            now=datetime(2026, 7, 22, 12, tzinfo=afdian.SHANGHAI),
        )
        record = result.payload["sponsors"][0]
        self.assertEqual(record["status"], "historical")
        self.assertEqual(record["placement"], "regular")
        self.assertEqual(record["emphasis"], "bold")

    def test_duplicate_rows_merge_rights_and_use_latest_account_nickname(self):
        earlier = _sponsor("account", name="Old", started="2025-01-01T00:00:00",
                           plans=[_plan("p80", 80, "2026-06-01T00:00:00")])
        later = _sponsor("account", name="New", started="2026-07-01T00:00:00",
                         current_plan=_plan("p10", 10, "2026-08-01T00:00:00"))
        now = datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI)
        for rows in ([earlier, later, earlier], [later, earlier, later]):
            result = _sync(rows, [], _config(), now=now)
            self.assertEqual(len(result.payload["sponsors"]), 1)
            record = result.payload["sponsors"][0]
            self.assertEqual(record["name"], "New")
            self.assertEqual(record["emphasis"], "bold")
            self.assertEqual(record["firstSupportedAt"], _timestamp("2025-01-01T00:00:00"))

    def test_signed_state_rejects_tampering_and_secret_rotation(self):
        result = _sync(
            [_sponsor("private-account-id", name="Public name", started="2025-01-01T00:00:00",
                      current_plan=_plan("p80", 80, "2026-08-01T00:00:00"))],
            [], _config(), now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
        )
        state = result.payload["identityState"]
        self.assertNotIn("private-account-id", json.dumps(result.payload))
        self.assertEqual(len(identities.verify_state(state, IDENTITY_SECRET)), 1)
        with self.assertRaisesRegex(ValueError, "signature does not match"):
            identities.verify_state(state, "different-secret")
        state["accounts"][0]["emphasis"] = "normal"
        with self.assertRaisesRegex(ValueError, "signature does not match"):
            identities.verify_state(state, IDENTITY_SECRET)

    def test_config_removes_the_old_minimum_and_unknown_orders_are_not_guessed(self):
        config = afdian.load_config()
        self.assertEqual(config.collective_one_time_maximum, Decimal("10"))
        row = _sponsor("account", started="2026-01-01T00:00:00")
        result = _sync(
            [row], [_order("account", plan_id="unknown-plan", amount="200")],
            _config(), now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
            one_time_public_user_ids=frozenset({"account"}),
        )
        self.assertEqual(result.payload["sponsors"], [])

    def test_known_first_payment_takes_precedence_over_account_creation(self):
        row = _sponsor("account", started="2026-06-01T12:30:00",
                       current_plan=_plan("p30", 30, "2026-08-01T00:00:00"))
        row["create_time"] = _timestamp("2024-01-01T00:00:00")
        result = _sync([row], [], _config(), now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI))
        self.assertEqual(result.payload["sponsors"][0]["firstSupportedAt"], _timestamp("2026-06-01T12:30:00"))

    def test_public_state_is_encrypted_and_reuses_ciphertext_when_unchanged(self):
        account = {
            "key": identities.account_key("private-account", IDENTITY_SECRET),
            "name": "Public nickname", "acknowledgement": "individual",
            "emphasis": "normal", "firstSupportedAt": _timestamp("2026-01-01T12:30:00"),
            "kind": "monthly",
        }
        state = identities.sign_state([account], IDENTITY_SECRET)
        envelope = identities.seal_state(state, IDENTITY_SECRET)
        self.assertEqual(set(envelope), {"schemaVersion", "algorithm", "ciphertext"})
        self.assertNotIn("Public nickname", json.dumps(envelope))
        self.assertNotIn(account["key"], json.dumps(envelope))
        self.assertEqual(identities.open_state(envelope, IDENTITY_SECRET), state)
        self.assertEqual(identities.seal_state(state, IDENTITY_SECRET, previous_envelope=envelope), envelope)
        changed = identities.sign_state([{**account, "name": "New nickname"}], IDENTITY_SECRET)
        updated = identities.seal_state(changed, IDENTITY_SECRET, previous_envelope=envelope)
        self.assertNotEqual(updated, envelope)
        self.assertEqual(identities.open_state(updated, IDENTITY_SECRET), changed)

    def test_encrypted_state_rejects_wrong_keys_and_modified_ciphertext(self):
        state = identities.sign_state([], IDENTITY_SECRET)
        envelope = identities.seal_state(state, IDENTITY_SECRET)
        with self.assertRaisesRegex(ValueError, "authentication failed"):
            identities.open_state(envelope, "wrong-key")
        encrypted = bytearray(base64.urlsafe_b64decode(envelope["ciphertext"]))
        encrypted[-1] ^= 1
        modified = {**envelope, "ciphertext": base64.urlsafe_b64encode(encrypted).decode("ascii")}
        with self.assertRaisesRegex(ValueError, "authentication failed"):
            identities.open_state(modified, IDENTITY_SECRET)
        with self.assertRaisesRegex(ValueError, "Invalid encrypted"):
            identities.open_state(state, IDENTITY_SECRET)

    def test_explicit_hidden_choice_wins_over_a_reveal_request(self):
        now = datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI)
        row = _sponsor("account", name="Name", started="2026-01-01T00:00:00",
                       current_plan=_plan("p30", 30, "2026-08-01T00:00:00"))
        hidden = _sync([row], [], _config(), now=now, hidden_user_ids=frozenset({"account"}))
        again = _sync(
            [row], [], _config(), now=now, previous_state=hidden.payload["identityState"],
            hidden_user_ids=frozenset({"account"}), visible_user_ids=frozenset({"account"}),
        )
        self.assertEqual(again.payload["sponsors"], [])

    def test_monthly_diagnosis_does_not_count_one_time_collective_names_as_monthly(self):
        result = _sync(
            [_sponsor("monthly", started="2026-01-01T00:00:00"),
             _sponsor("once", started="2026-01-01T00:00:00")],
            [_order("monthly", plan_id="p10", amount="10"), _order("once", amount="10")],
            _config(), now=datetime(2026, 7, 22, tzinfo=afdian.SHANGHAI),
            one_time_public_user_ids=frozenset({"once"}), diagnose_love=True,
        )
        self.assertEqual(result.love_diagnostics["published_love_accounts"], 1)
        self.assertEqual(result.love_diagnostics["published_collective_accounts"], 2)

if __name__ == "__main__":
    unittest.main()
