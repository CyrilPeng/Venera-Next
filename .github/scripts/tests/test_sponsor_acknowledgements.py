import copy
import json
import sys
import unittest
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import sponsor_acknowledgements as acknowledgements
import sponsor_identity_state as identities
import sync_afdian_sponsors as afdian

SECRET = "acknowledgement-test-secret"
NOW = datetime(2026, 12, 4, 12, tzinfo=timezone.utc)


def stamp(day):
    return int(datetime.fromisoformat(day + "T00:00:00+00:00").timestamp())


def account(identifier="automatic", name="Automatic nickname", *, emphasis="bold", acknowledgement="individual"):
    return {"key": identities.account_key(identifier, SECRET), "name": name,
            "acknowledgement": acknowledgement, "emphasis": emphasis,
            "firstSupportedAt": stamp("2026-10-01"), "kind": "monthly"}


def recent(person, amount=80, last="2026-11-01", tier=80):
    return {"accountKey": person["key"], "lastSupportedAt": stamp(last),
            "totalPaidCents": int(Decimal(str(amount)) * 100), "highestMonthlyTier": tier}


def manual(identifier="manual", name="Manual nickname", *, total="80.00", last="2026-11-01", **extra):
    return {"id": identifier, "name": name, "visible": True,
            "acknowledgement": "individual", "emphasis": "normal",
            "firstSupportedAt": "2026-10-01T00:00:00Z", "lastSupportedAt": last + "T00:00:00Z",
            "totalPaidCny": total, "highestMonthlyTierCny": "0", **extra}


def document(*rows, updated="2026-12-04T00:00:00Z"):
    return {"schemaVersion": 1, "updatedAt": updated, "sponsors": list(rows)}


def build(people=(), payments=(), **kwargs):
    return acknowledgements.build_acknowledgements(list(people), list(payments), secret=SECRET, now=kwargs.pop("now", NOW), **kwargs)


class SponsorAcknowledgementsTest(unittest.TestCase):
    def test_three_real_eighty_yuan_payments_pin_an_expired_monthly_sponsor(self):
        person = {"user": {"user_id": "account", "name": "Three renewals"},
                  "first_pay_time": stamp("2026-10-01"), "last_pay_time": stamp("2026-10-01"),
                  "current_plan": {"plan_id": "p80", "price": "80.00", "pay_month": 1,
                                   "expire_time": stamp("2026-12-01")}}
        orders = [{"user_id": "account", "out_trade_no": f"order-{index}", "plan_id": "p80",
                   "status": 2, "product_type": 0, "total_amount": "80.00", "pay_time": stamp(day)}
                  for index, day in enumerate(["2026-10-01", "2026-11-01", "2026-11-30"])]
        result = afdian.build_sponsor_source([person], orders, afdian.SyncConfig(Decimal(10), {"p80": 80}, {}),
                                             now=NOW, identity_secret=SECRET)
        self.assertEqual(result.payload["sponsors"][0]["status"], "historical")
        self.assertEqual(result.payload["recentContributions"][0]["totalPaidCents"], 24000)
        catalog, _ = build(result.payload["identityState"]["accounts"], result.payload["recentContributions"])
        self.assertEqual(catalog["sections"]["individual"], [{"name": "Three renewals", "emphasis": "bold", "placement": "pinned"}])
        self.assertNotIn("historical", catalog["sections"])

    def test_duplicate_failed_and_unidentified_orders_cannot_inflate_cumulative_support(self):
        person = {"user": {"user_id": "account", "name": "Two payments"},
                  "first_pay_time": stamp("2026-10-01"), "last_pay_time": stamp("2026-10-01"),
                  "update_time": stamp("2030-01-01"),
                  "current_plan": {"plan_id": "p80", "price": "80", "expire_time": stamp("2026-12-31")}}
        paid = {"user_id": "account", "out_trade_no": "one", "plan_id": "p80", "status": 2,
                "product_type": 0, "total_amount": "80", "pay_time": stamp("2026-11-01")}
        orders = [paid, dict(paid), {**paid, "out_trade_no": "two", "pay_time": stamp("2026-11-02")},
                  {**paid, "out_trade_no": "failed", "status": 1, "total_amount": "800", "pay_time": stamp("2026-12-01")},
                  {key: value for key, value in paid.items() if key != "out_trade_no"}]
        result = afdian.build_sponsor_source([person], orders, afdian.SyncConfig(Decimal(10), {"p80": 80}, {}), now=NOW, identity_secret=SECRET)
        self.assertEqual(result.payload["recentContributions"][0]["totalPaidCents"], 16000)
        self.assertEqual(result.payload["recentContributions"][0]["lastSupportedAt"], stamp("2026-11-02"))

    def test_above_two_hundred_monthly_tiers_remain_recognized(self):
        config = afdian.SyncConfig(Decimal(10), {}, {})
        unknown = set()
        self.assertEqual(afdian._tier_for_plan({"plan_id": "p300", "price": "900", "pay_month": 3}, config, unknown)[0], 300)
        person = account()
        catalog, _ = build([person], [recent(person, amount=0, tier=300)])
        self.assertEqual(catalog["sections"]["individual"][0]["placement"], "pinned")

    def test_each_group_follows_latest_payment_and_never_amount_rank(self):
        people = [account("large", "Larger older"), account("small", "Smaller newer"), account("ordinary", "Ordinary newest")]
        payments = [recent(people[0], amount=1000, last="2026-10-02"), recent(people[1], amount=200, last="2026-11-01"),
                    recent(people[2], amount=30, last="2026-12-01", tier=30)]
        catalog, _ = build(people, payments)
        self.assertEqual([row["name"] for row in catalog["sections"]["individual"]], ["Smaller newer", "Larger older", "Ordinary newest"])

    def test_confirmed_kofi_monthly_rights_match_afdian_emphasis(self):
        catalog, _ = build(kofi_document=document(manual(total="80", highestMonthlyTierCny="80")))
        self.assertEqual(catalog["sections"]["individual"][0]["emphasis"], "bold")

    def test_tampering_with_a_recent_payment_total_invalidates_its_source_signature(self):
        person = account()
        payments = [recent(person)]
        signature = acknowledgements.sign_recent_contributions(payments, SECRET)
        acknowledgements.verify_recent_contributions(payments, signature, SECRET)
        payments[0]["totalPaidCents"] = 20000
        with self.assertRaisesRegex(ValueError, "signature does not match"):
            acknowledgements.verify_recent_contributions(payments, signature, SECRET)

    def test_repeated_manual_import_changes_neither_sort_order_nor_ciphertext(self):
        source = document(manual("older", "Older nickname", last="2026-10-01"), manual("newer", "Newer nickname"))
        first, envelope = build(kofi_document=source)
        second, repeated = build(kofi_document=copy.deepcopy(source), previous_envelope=envelope, now=NOW + timedelta(days=1))
        self.assertEqual(first, second)
        self.assertEqual(envelope, repeated)
        self.assertEqual([row["name"] for row in second["sections"]["individual"]], ["Newer nickname", "Older nickname"])

    def test_a_new_payment_moves_one_account_without_duplicate_entries(self):
        first = document(manual("old", "Older nickname", last="2026-10-01"), manual("new", "Newer nickname"))
        _, envelope = build(kofi_document=first)
        changed = document(manual("old", "Older nickname", total="160", last="2026-12-02"), manual("new", "Newer nickname"))
        catalog, _ = build(kofi_document=changed, previous_envelope=envelope)
        self.assertEqual([row["name"] for row in catalog["sections"]["individual"]], ["Older nickname", "Newer nickname"])

    def test_same_names_stay_separate_without_an_explicit_cross_platform_association(self):
        person = account(name="Same nickname")
        catalog, _ = build([person], [recent(person)], kofi_document=document(manual(name="Same nickname")))
        self.assertEqual(len(catalog["sections"]["individual"]), 2)

    def test_confirmed_cross_platform_records_combine_amounts_and_appear_once(self):
        person = account("linked", "Linked nickname")
        catalog, _ = build([person], [recent(person)], kofi_document=document(manual(name="Linked nickname", total="130", afdianUserId="linked")))
        self.assertEqual(catalog["sections"]["individual"], [{"name": "Linked nickname", "emphasis": "bold", "placement": "pinned"}])

    def test_later_association_merges_existing_manual_identity_and_preserves_hidden_choice(self):
        hidden = manual(name=None, visible=False, total="130")
        _, previous = build(kofi_document=document(hidden))
        person = account("linked", "Linked nickname")
        catalog, envelope = build([person], [recent(person)], kofi_document=document(manual(total="130", afdianUserId="linked")), previous_envelope=previous)
        self.assertEqual(catalog["sections"]["individual"], [])
        self.assertEqual(len(acknowledgements.open_acknowledgement_state(envelope, SECRET)["records"]), 1)

    def test_explicit_hide_wins_over_another_linked_visible_row_in_the_same_document(self):
        person = account("linked", "Linked nickname")
        source = document(manual("one", None, visible=False, afdianUserId="linked"),
                          manual("two", "Linked nickname", afdianUserId="linked", restoreVisibility=True))
        catalog, _ = build([person], [recent(person)], kofi_document=source)
        self.assertEqual(catalog["sections"]["individual"], [])

    def test_restoring_afdian_cannot_override_a_linked_kofi_opt_out(self):
        person = account("linked", "Linked nickname")
        hidden = document(manual(name=None, visible=False, afdianUserId="linked"))
        _, previous = build([{**person, "name": None}], [recent(person)],
                            revoked_keys=(person["key"],), kofi_document=hidden)
        catalog, envelope = build([person], [recent(person)], revealed_keys=(person["key"],),
                                  kofi_document=hidden, previous_envelope=previous)
        self.assertEqual(catalog["sections"]["individual"], [])
        private = acknowledgements.open_acknowledgement_state(envelope, SECRET)
        self.assertIn(person["key"], acknowledgements.hidden_identity_keys(private))

    def test_existing_cross_platform_association_cannot_move_another_accounts_payments(self):
        first, second = account("first"), account("second")
        _, previous = build([first, second], [recent(first), recent(second)],
                            kofi_document=document(manual(afdianUserId="first")))
        with self.assertRaisesRegex(ValueError, "association cannot be reassigned"):
            build([first, second], [recent(first), recent(second)], previous_envelope=previous,
                  kofi_document=document(manual(afdianUserId="second")))

    def test_hidden_manual_account_requires_explicit_restoration_and_keeps_acquired_rights(self):
        _, first = build(kofi_document=document(manual(total="240")))
        _, hidden = build(kofi_document=document(manual(name=None, total="240", visible=False)), previous_envelope=first)
        catalog, still_hidden = build(kofi_document=document(manual(name="Renamed nickname", total="250")), previous_envelope=hidden)
        self.assertEqual(catalog["sections"]["individual"], [])
        restored, _ = build(kofi_document=document(manual(name="Renamed nickname", total="250", restoreVisibility=True)), previous_envelope=still_hidden)
        self.assertEqual(restored["sections"]["individual"][0]["placement"], "pinned")

    def test_omitting_manual_data_does_not_delete_previously_confirmed_supporters(self):
        _, previous = build(kofi_document=document(manual()))
        catalog, _ = build(kofi_document=document(), previous_envelope=previous)
        self.assertEqual(catalog["sections"]["individual"][0]["name"], "Manual nickname")

    def test_cumulative_decrease_requires_an_explicit_reviewed_correction(self):
        _, previous = build(kofi_document=document(manual(total="240")))
        with self.assertRaisesRegex(ValueError, "cumulative contribution decreased"):
            build(kofi_document=document(manual(total="160")), previous_envelope=previous)
        catalog, _ = build(kofi_document=document(manual(total="160")), previous_envelope=previous, allow_correction=True)
        self.assertEqual(catalog["sections"]["individual"][0]["placement"], "regular")

    def test_older_manual_snapshot_cannot_restore_an_outdated_list(self):
        _, previous = build(kofi_document=document(manual(total="240")))
        with self.assertRaisesRegex(ValueError, "older Ko-fi document"):
            build(kofi_document=document(manual(total="250"), updated="2026-12-03T00:00:00Z"), previous_envelope=previous)

    def test_amounts_identities_and_payment_dates_do_not_leak_into_public_records(self):
        catalog, envelope = build(kofi_document=document(manual("private-id@example.test", "Public nickname", total="240")))
        for row in catalog["sections"]["individual"]:
            self.assertEqual(set(row), {"name", "emphasis", "placement"})
        encoded = json.dumps(catalog)
        self.assertNotIn("private-id@example.test", encoded)
        self.assertNotIn("totalPaid", encoded)
        self.assertNotIn("lastSupportedAt", encoded)
        self.assertEqual(set(envelope), {"schemaVersion", "algorithm", "ciphertext"})
        self.assertNotIn("Public nickname", json.dumps(envelope))

    def test_wrong_secret_or_tampered_state_stops_synchronization(self):
        _, envelope = build(kofi_document=document(manual()))
        with self.assertRaisesRegex(ValueError, "authentication failed"):
            acknowledgements.open_acknowledgement_state(envelope, "different-secret")
        broken = {**envelope, "ciphertext": envelope["ciphertext"][:-3] + "abc"}
        with self.assertRaisesRegex(ValueError, "authentication failed"):
            acknowledgements.open_acknowledgement_state(broken, SECRET)

    def test_manual_data_rejects_ambiguous_dates_amounts_and_unexpected_private_fields(self):
        cases = [manual(lastSupportedAt="2026-11-01"), manual(total="NaN"), manual(total="80.001"),
                 manual(email="private@example.test"), manual(acknowledgement="collective", emphasis="bold")]
        for row in cases:
            with self.subTest(row=row), self.assertRaises(ValueError):
                build(kofi_document=document(row))
        with self.assertRaisesRegex(ValueError, "Duplicate"):
            build(kofi_document=document(manual(), manual()))


if __name__ == "__main__":
    unittest.main()
