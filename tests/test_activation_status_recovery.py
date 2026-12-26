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


    def test_service_worker_purges_legacy_payruxa_and_genzbag_shell_caches(self):
        service_worker = (ROOT / "sw.js").read_text(encoding="utf-8")
        self.assertIn("payruxa-shell-v133", service_worker)
        self.assertIn("key.startsWith('genzbag-') || key.startsWith('payruxa-')", service_worker)
        self.assertIn("key !== CACHE_NAME", service_worker)


    def test_legacy_basic_standard_premium_membership_workspace_is_removed(self):
        page = (ROOT / "index.html").read_text(encoding="utf-8")
        styles = (ROOT / "payruxa-platform.css").read_text(encoding="utf-8")
        self.assertNotIn('id="memberPlanPage"', page)
        self.assertNotIn("renderMemberPlanDashboard", page)
        self.assertNotIn("getActivationPackageCode", page)
        self.assertIn("#memberPlanPage,.member-plan-panel{display:none!important}", styles)

    def test_activation_status_and_pricing_requests_have_timeouts(self):
        self.assertIn("function withPayruxaRequestTimeout(", HTML)
        self.assertIn("Activation pricing is taking too long to load.", HTML)
        self.assertIn("We could not verify your activation status.", HTML)
        self.assertIn("Payruxa could not finish loading your account status.", HTML)

    def test_provider_status_check_only_runs_for_pending_payments(self):
        self.assertIn("const hasPendingActivation=initialStatus==='pending'||activationPendingAttempt?.userId===member.id;", HTML)
        self.assertIn("const shouldCheckProvider=hasPendingActivation", HTML)

    def test_auth_session_restore_has_a_bounded_timeout(self):
        self.assertIn("Your sign-in session is taking too long to verify.", HTML)
        self.assertIn("return await withPayruxaRequestTimeout(", HTML)

    def test_activation_fee_is_loaded_independently_from_checkout_and_status(self):
        self.assertIn("async function loadActivationFeeDisplay(member=currentMember)", HTML)
        self.assertIn("activation-price-display", HTML)
        self.assertIn("Independent activation fee display:", HTML)
        self.assertIn("if(member?.id&&status!=='verified')void loadActivationFeeDisplay(member);", HTML)

    def test_activation_fee_requests_are_coalesced_and_cached_per_member(self):
        self.assertIn("activationPricingCacheUserId", HTML)
        self.assertIn("activationPricingPromiseUserId", HTML)
        self.assertIn("if(activationPricingPromise&&activationPricingPromiseUserId===member.id)return activationPricingPromise;", HTML)
        self.assertIn("activationPricingCache=data;", HTML)

    def test_dashboard_startup_errors_do_not_leave_initial_loading_screen(self):
        self.assertIn("Payruxa dashboard startup failed:", HTML)
        self.assertIn("We could not finish checking your account. Tap Retry connection", HTML)

    def test_retry_restarts_dashboard_after_startup_failure(self):
        self.assertIn("window.__payruxaDashboardStartupRecoveryRequired=true", HTML)
        self.assertIn("window.__payruxaDashboardStartupRecoveryRequired=false", HTML)
        self.assertIn("await showDashboard();", HTML)

    def test_no_separate_activation_frontend_file_is_referenced(self):
        self.assertNotIn("activation.html", HTML)
        self.assertNotIn("activation.js", HTML)
        self.assertNotIn("activation.css", HTML)


if __name__ == "__main__":
    unittest.main()
