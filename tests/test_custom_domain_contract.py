from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]

BROWSER_FUNCTIONS = (
    "activation-checkout",
    "activation-international-checkout",
    "activation-price-display",
    "admin-management",
    "marketplace-checkout",
    "marketplace-download",
    "marketplace-fulfilment",
    "obpay-africa-activation",
    "obpay-africa-admin",
    "signup-availability",
    "username-signin",
    "wallet-topup",
    "withdrawal-payout",
)


class CustomDomainContractTests(unittest.TestCase):
    def test_browser_edge_functions_allow_payruxa_origin(self):
        for slug in BROWSER_FUNCTIONS:
            with self.subTest(function=slug):
                source = (ROOT / "supabase" / "functions" / slug / "index.ts").read_text(encoding="utf-8")
                self.assertIn("https://payruxa.com", source)
                self.assertNotIn('"Access-Control-Allow-Origin": "https://world-inc-dev.github.io"', source)
                self.assertNotIn('"Access-Control-Allow-Origin":"https://world-inc-dev.github.io"', source)

    def test_launch_signup_allows_apex_and_www_custom_domains(self):
        source = (ROOT / "supabase/functions/launch-notify-signup/index.ts").read_text(encoding="utf-8")
        self.assertIn('"https://payruxa.com"', source)
        self.assertIn('"https://www.payruxa.com"', source)

    def test_provider_redirects_use_custom_domain(self):
        for path in (
            "supabase/functions/activation-checkout/index.ts",
            "supabase/functions/obpay-africa-activation/index.ts",
            "supabase/functions/activation-international-checkout/index.ts",
        ):
            with self.subTest(path=path):
                source = (ROOT / path).read_text(encoding="utf-8")
                self.assertNotIn("https://world-inc-dev.github.io/Payruxa/", source)
                self.assertIn("https://payruxa.com/", source)

    def test_launch_email_links_use_custom_domain(self):
        source = (ROOT / "supabase/functions/launch-notify-dispatch/index.ts").read_text(encoding="utf-8")
        self.assertIn("https://payruxa.com/", source)
        self.assertNotIn("https://world-inc-dev.github.io/Payruxa/", source)

    def test_production_health_checks_track_current_domain_and_service_worker(self):
        source = (ROOT / "tools/production_health_check.py").read_text(encoding="utf-8")
        self.assertIn('default="https://payruxa.com/"', source)
        self.assertIn('marker="payruxa-shell-v111"', source)
        self.assertIn("payruxa-platform.css?v=20261226-17", source)
        for marker in ("html.genz-app-shell-hidden #sidebar", "payruxa-public-shell-boot-guard-v1", "payruxa-public-landing-green-hero-v1", "payruxa-public-shell-isolation-and-background-v1", "html:has(#publicLanding:not([hidden])) #sidebar", "payruxa-rank-solid-readable-v1", "payruxa-final-readable-text-and-referral-fit-v1", "#referralCommissionHistory", "html body #dashboard #referrals {", "html body #dashboard .page-view[hidden]"):
            self.assertIn(marker, source)
            self.assertIn('args.frontend + "payruxa-platform.css?v=20261226-17"', source)
        self.assertNotIn("payruxa-dashboard-redesign.css", source)
        self.assertIn('absent_marker="payruxa-returning-session-hint"', source)

    def test_readme_uses_current_production_domain(self):
        source = (ROOT / "README.md").read_text(encoding="utf-8")
        self.assertIn("https://payruxa.com/", source)
        self.assertNotIn("https://world-inc-dev.github.io/Payruxa/", source)


if __name__ == "__main__":
    unittest.main()
