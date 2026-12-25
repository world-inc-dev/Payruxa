from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
HTML = (ROOT / "index.html").read_text(encoding="utf-8")
CSS = (ROOT / "payruxa-platform.css").read_text(encoding="utf-8")


class ActivationStatusRecoveryTests(unittest.TestCase):
    def test_profile_lookup_failure_does_not_lock_verified_status_query(self):
        self.assertIn("const activationError=initialActivationResult.error||null;", HTML)
        self.assertIn("Activation country lookup unavailable; using the signed-in profile country fallback:", HTML)

    def test_checkout_country_uses_signed_in_metadata_when_profile_read_fails(self):
        self.assertIn("const metadataCountryCode=authUser?.user_metadata?.country_code", HTML)
        self.assertIn("profile?.country_code||metadataCountryCode", HTML)

    def test_activation_retry_is_recoverable_and_accessible(self):
        self.assertIn("Checking securely…", HTML)
        self.assertIn("Retry connection", HTML)
        self.assertIn("aria-busy", HTML)

    def test_activation_layout_uses_payruxa_brand_palette_and_mobile_rules(self):
        self.assertIn("PAYRUXA ACTIVATION EXPERIENCE — single authoritative final layer v1", CSS)
        self.assertIn("linear-gradient(100deg,#6534b5 0%,#963fc0 58%,#df4c9c 100%)", CSS)
        self.assertIn("@media(max-width:600px)", CSS)

    def test_legacy_three_package_section_is_removed_and_hidden_is_enforced(self):
        self.assertNotIn("const packageSection=document.querySelector('.genz-fast-package-section');", HTML)
        self.assertNotIn("if(packageSection){", HTML)
        self.assertIn("#genzActivationGate [hidden]", CSS)
        self.assertIn(".genz-fast-package-section{", CSS)
        self.assertNotIn("html body #genzActivationGate .genz-fast-package-section,", CSS)

    def test_no_separate_activation_frontend_file_is_referenced(self):
        self.assertNotIn("activation.html", HTML)
        self.assertNotIn("activation.js", HTML)
        self.assertNotIn("activation.css", HTML)


if __name__ == "__main__":
    unittest.main()
