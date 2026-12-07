import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MIGRATION = ROOT / "database" / "patches" / "20261207_obpay_africa_non_uganda_activation.sql"
SQL = MIGRATION.read_text(encoding="utf-8")


class ObPayAfricaMigrationContractTests(unittest.TestCase):
    def test_candidate_countries_and_currencies_match_rollout(self):
        country_seed = re.search(
            r"insert into public\.obpay_africa_country_settings\b(.*?)"
            r"on conflict \(country_code\) do nothing;",
            SQL,
            flags=re.IGNORECASE | re.DOTALL,
        )
        self.assertIsNotNone(country_seed)
        pairs = dict(re.findall(r"\('([A-Z]{2})','[^']*','([A-Z]{3})'", country_seed.group(1)))
        self.assertEqual(pairs, {
            "TZ": "TZS", "KE": "KES", "RW": "RWF", "BI": "BIF",
            "NG": "NGN", "GH": "GHS", "SN": "XOF", "CI": "XOF",
            "ZM": "ZMW", "SL": "SLE", "CD": "CDF", "CM": "XAF",
        })

    def test_candidate_collections_default_disabled_and_uganda_excluded(self):
        self.assertRegex(SQL, r"collection_enabled\s+boolean\s+not null\s+default false")
        self.assertRegex(SQL, r"country_code <> 'UG'")
        country_seed = re.search(
            r"insert into public\.obpay_africa_country_settings\b(.*?)"
            r"on conflict \(country_code\) do nothing;",
            SQL,
            flags=re.IGNORECASE | re.DOTALL,
        )
        self.assertIsNotNone(country_seed)
        self.assertNotIn("collection_enabled", country_seed.group(1).lower())
        self.assertNotRegex(country_seed.group(1), r"\('UG',")

    def test_shared_attempt_constraint_keeps_existing_international_group(self):
        self.assertRegex(
            SQL,
            r"activation_payment_attempts_country_group_check\s+"
            r"check\s*\(country_group\s*=\s*any\s*\(array\["
            r"'uganda','east_africa','other_africa','international','africa'",
        )

    def test_status_rpc_is_service_only_and_idempotent(self):
        self.assertIn(
            "revoke all on function public.process_obpay_africa_activation_status"
            "(text,text,numeric,text) from public, anon, authenticated;",
            SQL,
        )
        self.assertIn(
            "grant execute on function public.process_obpay_africa_activation_status"
            "(text,text,numeric,text) to service_role;",
            SQL,
        )
        function_start = SQL.index(
            "create or replace function public.process_obpay_africa_activation_status"
        )
        function = SQL[function_start:]
        self.assertRegex(function, r"select \* into v_attempt\s+from public\.activation_payment_attempts"
                                  r"\s+where transaction_reference = btrim\(p_reference\)\s+for update")
        self.assertIn("'duplicate_completed_transaction'", function)
        self.assertIn("p_amount is distinct from v_attempt.expected_amount", function)
        self.assertLess(
            function.index("if v_attempt.status = 'completed' then"),
            function.index("insert into public.activation_payment_submissions"),
        )

    def test_only_verified_success_activates_and_failure_is_terminal(self):
        function_start = SQL.index(
            "create or replace function public.process_obpay_africa_activation_status"
        )
        function = SQL[function_start:]
        self.assertIn("if p_status = 'success' then v_event := 'collection.success';", function)
        self.assertIn("elsif p_status = 'failed' then v_event := 'collection.failed';", function)
        self.assertIn("'outcome', 'still_pending'", function)
        failed_transition = function.index("set status = 'failed', completed_at = now()")
        activation_insert = function.index("insert into public.activation_payment_submissions")
        verified_transition = function.index("set status = 'verified', reviewed_at = now(), activated_at = now()")
        self.assertLess(failed_transition, activation_insert)
        self.assertLess(activation_insert, verified_transition)


if __name__ == "__main__":
    unittest.main()
