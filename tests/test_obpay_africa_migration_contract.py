import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MIGRATION = ROOT / "database" / "patches" / "20261207_obpay_africa_non_uganda_activation.sql"
CORRECTION = ROOT / "database" / "patches" / "20261207_obpay_africa_preserve_international_group.sql"
GRANT_HARDENING = ROOT / "database" / "patches" / "20261207_activation_submission_grant_hardening.sql"
SCHEMA_AUDIT = ROOT / "database" / "diagnostics" / "20261207_obpay_africa_schema_audit.sql"
ATOMIC_CONFIG = ROOT / "database" / "patches" / "20261207_obpay_africa_atomic_admin_config.sql"
ADMIN_FUNCTION = ROOT / "supabase" / "functions" / "obpay-africa-admin" / "index.ts"
SQL = MIGRATION.read_text(encoding="utf-8")
CORRECTION_SQL = CORRECTION.read_text(encoding="utf-8")
GRANT_HARDENING_SQL = GRANT_HARDENING.read_text(encoding="utf-8")
SCHEMA_AUDIT_SQL = SCHEMA_AUDIT.read_text(encoding="utf-8")
ATOMIC_CONFIG_SQL = ATOMIC_CONFIG.read_text(encoding="utf-8")
ADMIN_FUNCTION_TS = ADMIN_FUNCTION.read_text(encoding="utf-8")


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

    def test_corrective_patch_is_guarded_and_preserves_existing_country_groups(self):
        self.assertIn("Do not execute until reviewed and authorized.", CORRECTION_SQL)
        self.assertIn("country_group not in ('uganda','east_africa','other_africa','international','africa')",
                      CORRECTION_SQL)
        self.assertIn("raise exception", CORRECTION_SQL.lower())
        normalized_sql = " ".join(CORRECTION_SQL.split())
        self.assertIn(
            "check (country_group = any (array[ 'uganda','east_africa',"
            "'other_africa','international','africa'",
            normalized_sql,
        )
        self.assertNotRegex(CORRECTION_SQL.lower(), r"\b(update|delete|insert)\s+public\.")

    def test_grant_hardening_preserves_read_access_and_revokes_unsafe_privileges(self):
        self.assertIn("Do not execute until reviewed.", GRANT_HARDENING_SQL)
        self.assertIn(
            "revoke maintain, references, trigger, truncate",
            " ".join(GRANT_HARDENING_SQL.lower().split()),
        )
        self.assertIn("grant select on table public.activation_payment_submissions to authenticated",
                      " ".join(GRANT_HARDENING_SQL.lower().split()))

    def test_schema_audit_checks_authenticated_table_privileges_from_catalog_acl(self):
        self.assertIn("aclexplode", SCHEMA_AUDIT_SQL)
        self.assertIn("authenticated_non_read_grants", SCHEMA_AUDIT_SQL)

    def test_admin_config_and_audit_writes_use_one_service_only_transaction(self):
        function_start = ATOMIC_CONFIG_SQL.index(
            "create or replace function public.update_obpay_africa_country_config"
        )
        function = ATOMIC_CONFIG_SQL[function_start:]
        self.assertIn("security definer", function.lower())
        self.assertIn("set search_path = ''", function.lower())
        self.assertIn("coalesce(auth.role(), '') <> 'service_role'", function)
        self.assertIn("insert into public.admin_audit_logs", function.lower())
        self.assertIn("grant execute on function public.update_obpay_africa_country_config", function.lower())
        self.assertIn('admin.rpc("update_obpay_africa_country_config"', ADMIN_FUNCTION_TS)
        self.assertNotIn('.from("obpay_africa_activation_prices").upsert(', ADMIN_FUNCTION_TS)

if __name__ == "__main__":
    unittest.main()
