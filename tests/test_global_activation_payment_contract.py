import re
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MIGRATION = (ROOT / "supabase" / "migrations" / "20261207200014_global_activation_payment_routes.sql").read_text(encoding="utf-8")
DIAGNOSTIC = (ROOT / "database" / "diagnostics" / "20261208_global_activation_payment_routes_verify.sql").read_text(encoding="utf-8")
CHECKOUT = (ROOT / "supabase" / "functions" / "activation-international-checkout" / "index.ts").read_text(encoding="utf-8")
PAYMENT = (ROOT / "supabase" / "functions" / "activation-international-checkout" / "payment.ts").read_text(encoding="utf-8")
WEBHOOK = (ROOT / "supabase" / "functions" / "activation-international-webhook" / "index.ts").read_text(encoding="utf-8")
CONFIG = (ROOT / "supabase" / "config.toml").read_text(encoding="utf-8")
ADMIN = (ROOT / "supabase" / "functions" / "admin-management" / "index.ts").read_text(encoding="utf-8")
ADMIN_UI = (ROOT / "admin.html").read_text(encoding="utf-8")


class GlobalActivationPaymentContractTests(unittest.TestCase):
    def test_all_new_country_and_provider_gates_default_closed(self):
        self.assertRegex(MIGRATION, r"enabled\s+boolean\s+not null\s+default false")
        self.assertRegex(MIGRATION, r"merchant_approved\s+boolean\s+not null\s+default false")
        self.assertRegex(MIGRATION, r"live_tested\s+boolean\s+not null\s+default false")
        self.assertIn("('obpay', 'ObPay', 'obpay', false", MIGRATION)
        country_rows = re.findall(
            r"\('([A-Z]{2})',\s*'([A-Z]{3})',\s*'((?:[^']|'')*)',\s*false\)",
            MIGRATION,
        )
        self.assertEqual(len(country_rows), 74)
        self.assertEqual(len({country for country, _, _ in country_rows}), 74)
        self.assertNotIn("UG", {country for country, _, _ in country_rows})
        self.assertNotRegex(
            MIGRATION,
            r"insert\s+into\s+public\.activation_global_(payment_routes|activation_prices)",
        )

    def test_database_supports_country_currency_network_and_secure_provider_configuration(self):
        self.assertIn("primary key (country_code, currency)", MIGRATION)
        self.assertIn("provider_network_code text", MIGRATION)
        self.assertIn("mobile_network_parameter", MIGRATION)
        self.assertIn("checkout_hosts text[]", MIGRATION)
        self.assertIn("webhook_event_names text[]", MIGRATION)
        self.assertIn("secret_name = 'OBPAY_SECRET_KEY'", MIGRATION)

    def test_attempt_creation_and_activation_are_service_only_idempotent(self):
        for signature in (
            "create_configured_activation_attempt(uuid,uuid,text)",
            "record_configured_activation_response(text,text,text,text)",
            "process_configured_activation_status(text,text,numeric,text,text,text)",
        ):
            self.assertIn(f"revoke all on function public.{signature}", MIGRATION)
            self.assertIn(f"to service_role;", MIGRATION)
        self.assertIn("pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0))", MIGRATION)
        self.assertIn("where quote_id = p_quote_id and user_id = p_user_id", MIGRATION)
        self.assertIn("duplicate_completed_transaction", MIGRATION)
        self.assertIn("p_amount is distinct from v_attempt.expected_amount", MIGRATION)
        self.assertIn("upper(btrim(coalesce(p_currency, ''))) <> upper(v_attempt.currency)", MIGRATION)
        self.assertIn("set status = 'verified', reviewed_at = now(), activated_at = now()", MIGRATION)

    def test_hosted_card_routes_use_configured_https_hosts_and_private_url_storage(self):
        self.assertIn("isSecureHostedCheckoutUrl", CHECKOUT)
        self.assertIn("provider.checkout_hosts", CHECKOUT)
        self.assertIn("activation_payment_attempt_secure_data", CHECKOUT)
        self.assertIn("checkout.protocol !== \"https:\"", PAYMENT)
        self.assertIn("!allowed", PAYMENT)
        self.assertIn("payment_method = 'card'", MIGRATION)

    def test_webhook_is_signed_and_independently_verifies_exact_transaction_fields(self):
        self.assertIn("verifyWebhookSignature(rawBody, signature, webhookSecret)", WEBHOOK)
        self.assertIn("encodeURIComponent(attempt.transaction_reference)", WEBHOOK)
        self.assertIn("/api/public/v1/transactions/", WEBHOOK)
        self.assertIn("matchesConfiguredTransaction(lookupBody?.data", WEBHOOK)
        self.assertIn("verified.status !== parsed.payment.status", WEBHOOK)
        self.assertIn("verified.amount !== parsed.payment.amount", WEBHOOK)
        self.assertIn("verified.currency !== parsed.payment.currency", WEBHOOK)
        self.assertIn("webhook_event_names", WEBHOOK)

    def test_diagnostic_is_read_only_and_function_auth_modes_are_correct(self):
        self.assertNotRegex(
            DIAGNOSTIC.lower(),
            r"\b(insert|update|delete|alter|drop|create)\s+(into|table|function|policy|public\.)",
        )
        self.assertIn("[functions.activation-international-checkout]\nverify_jwt = true", CONFIG)
        self.assertIn("[functions.activation-international-webhook]\nverify_jwt = false", CONFIG)
        self.assertIn("'no_enabled_route_without_all_gates'", DIAGNOSTIC)

    def test_new_global_checkout_does_not_change_uganda_or_hardcode_country_coverage(self):
        self.assertIn("countryCode==='UG'?'activation-checkout':'activation-international-checkout'", (ROOT / "index.html").read_text(encoding="utf-8"))
        self.assertIn("obpay_africa_country_settings", CHECKOUT)
        self.assertIn("activation_global_country_settings", CHECKOUT)
        self.assertNotIn("isAfricaCountryCode", CHECKOUT)
        self.assertNotIn("OBPAY_LIVE_COLLECTION_COUNTRIES", CHECKOUT)

    def test_africa_keeps_legacy_mobile_money_and_allows_only_configured_card_routes(self):
        frontend = (ROOT / "index.html").read_text(encoding="utf-8")
        self.assertIn("getAfricaOptionsWithCard", CHECKOUT)
        self.assertIn('action === "quote" && body?.payment_method === "card"', CHECKOUT)
        self.assertIn('quote?.payment_method === "card"', CHECKOUT)
        self.assertIn("activationOptions?.checkout_mode==='africa_global_card'", frontend)
        self.assertIn("African Mobile Money payments must use the existing Africa checkout.", MIGRATION)
        self.assertIn("v_quote.payment_method <> 'card' and exists", MIGRATION)

    def test_global_admin_management_is_server_authorized_and_fail_closed(self):
        self.assertIn("get_global_payment_config", ADMIN)
        self.assertIn("save_global_provider", ADMIN)
        self.assertIn("save_global_country", ADMIN)
        self.assertIn("save_global_activation_price", ADMIN)
        self.assertIn("save_global_payment_route", ADMIN)
        self.assertIn("A live route requires merchant approval and authorized live-test evidence.", ADMIN)
        self.assertIn("global-payments", ADMIN_UI)
        self.assertIn("Card routes remain blocked", ADMIN_UI)


if __name__ == "__main__":
    unittest.main()
