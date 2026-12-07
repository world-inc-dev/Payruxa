import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MIGRATION = ROOT / "database" / "patches" / "20261207_obpay_africa_non_uganda_activation.sql"
EXPANSION_MIGRATION = ROOT / "database" / "patches" / "20261207_obpay_africa_remaining_countries.sql"
EXPANSION_DIAGNOSTIC = ROOT / "database" / "diagnostics" / "20261207_obpay_africa_remaining_countries_verify.sql"
CORRECTION = ROOT / "database" / "patches" / "20261207_obpay_africa_preserve_international_group.sql"
GRANT_HARDENING = ROOT / "database" / "patches" / "20261207_activation_submission_grant_hardening.sql"
SCHEMA_AUDIT = ROOT / "database" / "diagnostics" / "20261207_obpay_africa_schema_audit.sql"
ATOMIC_CONFIG = ROOT / "database" / "patches" / "20261207_obpay_africa_atomic_admin_config.sql"
ADMIN_FUNCTION = ROOT / "supabase" / "functions" / "obpay-africa-admin" / "index.ts"
COUNTRY_MODULE = ROOT / "supabase" / "functions" / "obpay-africa-activation" / "country.ts"
SQL = MIGRATION.read_text(encoding="utf-8")
EXPANSION_SQL = EXPANSION_MIGRATION.read_text(encoding="utf-8")
EXPANSION_DIAGNOSTIC_SQL = EXPANSION_DIAGNOSTIC.read_text(encoding="utf-8")
COUNTRY_MODULE_TS = COUNTRY_MODULE.read_text(encoding="utf-8")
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

    def test_expansion_adds_exactly_the_41_remaining_markets_and_currency_pairs(self):
        country_seed = re.search(
            r"insert into public\.obpay_africa_country_settings\b(.*?)"
            r"on conflict \(country_code\) do nothing;",
            EXPANSION_SQL,
            flags=re.IGNORECASE | re.DOTALL,
        )
        self.assertIsNotNone(country_seed)
        pairs = dict(re.findall(
            r"\('([A-Z]{2})','[^']*','([A-Z]{3})','(?:east_africa|other_africa)','\d+',\d+,array\[",
            country_seed.group(1),
        ))
        expected = {
            "DZ": "DZD", "AO": "AOA", "BJ": "XOF", "BW": "BWP", "BF": "XOF",
            "CV": "CVE", "CF": "XAF", "TD": "XAF", "KM": "KMF", "CG": "XAF",
            "DJ": "DJF", "EG": "EGP", "GQ": "XAF", "ER": "ERN", "SZ": "SZL",
            "ET": "ETB", "GA": "XAF", "GM": "GMD", "GN": "GNF", "GW": "XOF",
            "LS": "LSL", "LR": "LRD", "LY": "LYD", "MG": "MGA", "MW": "MWK",
            "ML": "XOF", "MR": "MRU", "MU": "MUR", "MA": "MAD", "MZ": "MZN",
            "NA": "NAD", "NE": "XOF", "ST": "STN", "SC": "SCR", "SO": "SOS",
            "ZA": "ZAR", "SS": "SSP", "SD": "SDG", "TG": "XOF", "TN": "TND",
            "ZW": "ZWG",
        }
        self.assertEqual(pairs, expected)
        self.assertFalse(set(pairs) & {"UG", "TZ", "KE", "RW", "BI", "NG", "GH", "SN", "CI", "ZM", "SL", "CD", "CM"})
        original_seed = re.search(
            r"insert into public\.obpay_africa_country_settings\b(.*?)"
            r"on conflict \(country_code\) do nothing;",
            SQL,
            flags=re.IGNORECASE | re.DOTALL,
        )
        self.assertIsNotNone(original_seed)
        original_pairs = dict(re.findall(
            r"\('([A-Z]{2})','[^']*','([A-Z]{3})'",
            original_seed.group(1),
        ))
        source_pairs = dict(re.findall(
            r"^\s*([A-Z]{2}): \"([A-Z]{3})\",?$",
            COUNTRY_MODULE_TS,
            flags=re.MULTILINE,
        ))
        self.assertEqual(source_pairs, {**original_pairs, **expected})

    def test_expansion_is_additive_and_never_enables_or_rewrites_market_settings(self):
        self.assertIn("Do not apply to production until reviewed and authorized.", EXPANSION_SQL)
        self.assertIn("on conflict (country_code) do nothing;", EXPANSION_SQL)
        self.assertIn("on conflict (country_code, package_code) do nothing;", EXPANSION_SQL)
        self.assertNotRegex(
            EXPANSION_SQL.lower(),
            r"\b(update|delete)\s+public\.obpay_africa_(country_settings|activation_prices)\b",
        )
        country_seed = re.search(
            r"insert into public\.obpay_africa_country_settings\b(.*?)"
            r"on conflict \(country_code\) do nothing;",
            EXPANSION_SQL,
            flags=re.IGNORECASE | re.DOTALL,
        )
        self.assertIsNotNone(country_seed)
        self.assertNotIn("collection_enabled", country_seed.group(1).lower())
        self.assertNotIn("payout_enabled", country_seed.group(1).lower())
        self.assertNotIn("merchant_live_confirmed", country_seed.group(1).lower())

    def test_expansion_accepts_country_phone_length_variants_and_preserves_old_lengths(self):
        self.assertIn("add column if not exists phone_national_lengths integer[]", EXPANSION_SQL)
        self.assertIn("coalesce(v_cfg.phone_national_lengths, array[v_cfg.phone_national_length])", EXPANSION_SQL)
        self.assertIn("v_national := substring(v_digits from length(v_cfg.phone_country_prefix) + 1)", EXPANSION_SQL)
        self.assertIn("v_national := regexp_replace(v_national, '^0', '')", EXPANSION_SQL)
        self.assertIn("length(v_national) = any(v_valid_lengths)", EXPANSION_SQL)
        self.assertIn("mobile-number national-length variants", EXPANSION_SQL)
        self.assertIn("('SZ','Eswatini','SZL','other_africa','268',8,array[8])", EXPANSION_SQL)
        self.assertIn("('LR','Liberia','LRD','other_africa','231',9,array[7,9])", EXPANSION_SQL)
        self.assertIn("('SO','Somalia','SOS','east_africa','252',9,array[7,8,9])", EXPANSION_SQL)
        self.assertIn(
            "revoke all on function public.obpay_africa_normalize_phone(text,text) from public, anon, authenticated;",
            EXPANSION_SQL,
        )
        self.assertIn(
            "grant execute on function public.obpay_africa_normalize_phone(text,text) to service_role;",
            EXPANSION_SQL,
        )

    def test_expansion_extends_both_currency_constraints_without_dropping_existing_currencies(self):
        constraint_lists = re.findall(
            r"check\s*\(currency\s*=\s*any\s*\(array\[(.*?)\]\)\)",
            EXPANSION_SQL,
            flags=re.IGNORECASE | re.DOTALL,
        )
        self.assertEqual(len(constraint_lists), 2)
        expected_currencies = {
            "UGX", "USD", "TZS", "KES", "RWF", "BIF", "NGN", "GHS", "XOF", "ZMW",
            "SLE", "CDF", "XAF", "DZD", "AOA", "BWP", "CVE", "KMF", "DJF", "EGP",
            "ERN", "SZL", "ETB", "GMD", "GNF", "LSL", "LRD", "LYD", "MGA", "MWK",
            "MRU", "MUR", "MAD", "MZN", "NAD", "STN", "SCR", "SOS", "ZAR", "SSP",
            "SDG", "TND", "ZWG",
        }
        for constraint_list in constraint_lists:
            self.assertEqual(set(re.findall(r"'([A-Z]{3})'", constraint_list)), expected_currencies)

    def test_expansion_diagnostic_is_read_only_and_checks_disabled_candidates(self):
        self.assertIn("'new_markets_remain_disabled'", EXPANSION_DIAGNOSTIC_SQL)
        self.assertIn("'original_12_market_settings_preserved'", EXPANSION_DIAGNOSTIC_SQL)
        self.assertIn("'currency_constraints_cover_all_market_currencies'", EXPANSION_DIAGNOSTIC_SQL)
        self.assertNotRegex(
            EXPANSION_DIAGNOSTIC_SQL.lower(),
            r"\b(insert|update|delete|alter|drop|create)\s+(into|table|function|policy|public\.)",
        )

if __name__ == "__main__":
    unittest.main()
