from pathlib import Path
import unittest
import re

ROOT = Path(__file__).resolve().parents[1]
HTML = (ROOT / "index.html").read_text(encoding="utf-8")
CSS = (ROOT / "payruxa-platform.css").read_text(encoding="utf-8")


class PublicLandingContractTests(unittest.TestCase):
    def test_restored_landing_identity_and_navigation_are_present(self):
        self.assertIn('<div class="public-landing" id="publicLanding" hidden>', HTML)
        self.assertIn("A HOME OF DIGITAL INCOME", HTML)
        self.assertIn("Smaller steps.", HTML)
        self.assertIn("LEARN · PERFORM TASKS · EARN", HTML)
        self.assertIn("hotel and app reviews", HTML)
        self.assertIn("listening to short previews", HTML)
        self.assertIn("chatting with registered members abroad", HTML)
        self.assertIn("Payruxa is a digital platform", HTML)
        self.assertIn("Everyday activities, explained simply.", HTML)
        self.assertNotIn("px-community-intro", HTML)
        self.assertNotIn('<section class="landing-final-cta"', HTML)
        self.assertIn("Bigger possibilities.", HTML)
        for section in ("#landingFeatures", "#landingMarketplace", "#landingFaq"):
            self.assertIn(section, HTML)
        self.assertIn('data-landing-auth="login"', HTML)
        self.assertIn('data-landing-auth="signup"', HTML)

    def test_foreign_chat_activity_uses_live_registered_member_presence(self):
        self.assertIn("Chat with members abroad", HTML)
        self.assertIn("Create an account to see live members", HTML)
        self.assertIn('<article id="landingActivityCommunity"', HTML)
        self.assertIn('data-landing-auth="signup">Create an account to see live members', HTML)
        self.assertEqual(HTML.count('class="landing-feature-image"'), 5)
        for activity in ("AI training", "Rate hotels", "Rate apps"):
            self.assertIn(activity, HTML)
        self.assertNotIn("NOW PLAYING", HTML)
        self.assertIn("payruxa-landing-featured-only-v1", CSS)
        self.assertIn('class="landing-feature-image-grid"', HTML)
        self.assertNotIn('class="landing-activity-list"', HTML)
        self.assertNotIn('class="landing-activity-row"', HTML)
        self.assertIn('href="#landingActivityAppReviews"', HTML)
        self.assertNotIn("Community profile · illustrative portrait", HTML)
        self.assertNotIn("Illustrative examples, not customer testimonials.", HTML)
        self.assertNotIn("Portraits are stock images.", HTML)
        self.assertNotIn("landing-testimonial-avatar", HTML)
        self.assertNotIn("landingHowItWorks", HTML)
        self.assertNotIn("landing-market-real-image", HTML)
        self.assertNotIn("FOR SHOPPERS", HTML)
        self.assertNotIn("FOR SERVICE SEEKERS", HTML)
        self.assertIn("Products and services will appear here as they are added through the Payruxa admin dashboard.", HTML)
        self.assertNotIn("Marketplace listings, activation and member activities are subject to platform rules and availability.", HTML)
        self.assertIn("Create your account, activate it, and get started.", HTML)
        self.assertNotIn("More ways to take part.", HTML)
        self.assertNotIn("landingStories", HTML)
        self.assertNotIn("landing-explore-card", HTML)
        self.assertNotIn("data-landing-filter=", HTML)
        image_grid = re.search(r'<div class="landing-feature-image-grid"[\s\S]*?</div>', HTML)
        self.assertIsNotNone(image_grid)
        ordered = [image_grid.group(0).index(name) for name in ("Chat with members abroad", "AI training", "Rate hotels", "Rate apps", "Listen to short previews")]
        self.assertEqual(ordered, sorted(ordered))
        self.assertIn('href="#landingActivityReviews"', HTML)
        app_review = re.search(r"<article[^>]*>[\s\S]*?<h3>Rate apps</h3>[\s\S]*?</article>", HTML)
        self.assertIsNotNone(app_review)
        self.assertIn('data-landing-auth="signup"', app_review.group(0))
        self.assertNotIn('class="landing-testimonial-card"', HTML)
        self.assertEqual(HTML.count('<details><summary>'), 9)
        self.assertNotIn("landing-testimonial-avatar", HTML)
        self.assertIn("AI training", HTML)
        self.assertIn("Rate hotels", HTML)
        self.assertIn("Rate apps", HTML)
        self.assertIn("Listen to short previews", HTML)
        self.assertNotIn("<h3>Tap Earnings</h3>", HTML)
        self.assertNotIn("Play the colour challenge", HTML)
        self.assertNotIn("See what you know", HTML)
        self.assertIn("What is Payruxa?", HTML)
        self.assertIn("The live directory shows only members who are online after you sign in.", HTML)
        self.assertNotIn("px-chat-profile", HTML)
        self.assertNotIn("payruxa-public-chat-demo-script", HTML)
        for fake in ("data-demo-person", "Maya N.", "Ethan R.", "Zuri K.", "Leo M.", "Nadia S.", "landing-demo-chat-panel"):
            self.assertNotIn(fake, HTML)
        self.assertIn("globalChatPresence.presenceState()", HTML)
        self.assertIn("globalChatPresence.track(presencePayload)", HTML)
        self.assertIn("Showing real registered members who are online.", HTML)
        self.assertIn('id="globalChat"', HTML)

    def test_public_landing_and_member_shell_remain_authentication_scoped(self):
        self.assertIn("function showPublicLanding()", HTML)
        self.assertIn("function showDashboard()", HTML)
        self.assertIn("setPublicShellInert(true)", HTML)
        self.assertIn("setPublicShellInert(false)", HTML)

    def test_styles_are_loaded_from_one_local_stylesheet(self):
        self.assertEqual(len(re.findall(r'href="./payruxa-platform.css\\?v=\\d{8}-\\d+"', HTML)), 1)
        self.assertNotIn("professional-ui.css", HTML)
        self.assertNotIn("payruxa-dashboard-redesign.css", HTML)
        self.assertNotRegex(HTML, r"<style\b")
        self.assertIn("PAYRUXA PLATFORM CSS — consolidated in original cascade order", CSS)
        self.assertIn("PAYRUXA DASHBOARD — single clean source of truth.", CSS)
        self.assertIn("PAYRUXA PUBLIC LANDING — single maintained design system.", CSS)
        self.assertIn("payruxa-marketplace-admin-curated-empty-state-v1", CSS)
        self.assertIn("payruxa-public-shell-isolation-and-background-v1", CSS)
        self.assertIn("html:has(#publicLanding:not([hidden])) #sidebar", CSS)
        self.assertIn("payruxa-public-landing-green-hero-v1", CSS)
        self.assertIn("payruxa-public-shell-boot-guard-v1", CSS)
        self.assertIn("payruxa-auth-online-indicator-preserved-v1", CSS)
        icon = (ROOT / "app-icon.svg").read_text(encoding="utf-8")
        self.assertIn("#8B5CF6", icon)
        self.assertIn("#EC4899", icon)
        self.assertNotIn("markGreen", icon)
        self.assertIn("./app-icon.svg?v=22", HTML)
        self.assertIn("ONLINE", HTML)
        self.assertIn("OVER 82 MILLION+ PEOPLE ONLINE", HTML)
        self.assertIn("./app-icon-180.png?v=1", HTML)
        self.assertIn("./app-icon-512.png?v=1", (ROOT / "manifest.webmanifest").read_text(encoding="utf-8"))
        self.assertIn('<link rel="apple-touch-icon" sizes="180x180" href="./app-icon-180.png?v=1">', HTML)
        self.assertNotIn('id="genzActivationSelectedPrice">UGX 18,000</strong>', HTML)
        self.assertIn("html.genz-app-booting #sidebar", CSS)
        self.assertIn("prefers-reduced-motion:reduce", CSS)

    def test_final_landing_overrides_win_over_legacy_declarations(self):
        marker = "PAYRUXA FINAL AUTHORITATIVE BRAND + LANDING STATUS OVERRIDES."
        self.assertIn(marker, CSS)
        final_css = CSS.rsplit(marker, 1)[1]
        self.assertIn("#publicLanding .landing-hero-live .landing-live-indicator", final_css)
        self.assertIn("width:15px!important", final_css)
        self.assertIn("font-size:18px!important", final_css)
        self.assertIn("font-size:21px!important", final_css)
        self.assertIn("#sidebar .sidebar-wordmark strong", final_css)
        self.assertIn("color:#173b2d!important", final_css)

    def test_landing_background_and_visibility_are_not_overridden_by_legacy_rules(self):
        self.assertNotIn('html:not([data-payruxa-theme="dark"]) body .public-landing', CSS)
        self.assertNotIn('.public-landing{background:#f6f9f7!important', CSS)
        self.assertNotIn('body.public-landing{background:var(--gz-canvas)!important', CSS)
        self.assertNotRegex(CSS, r'\.public-landing\s*\[data-reveal\]\s*\{[^}]*opacity\s*:\s*0')
        self.assertNotRegex(CSS, r'\.public-landing\s+\.px-tagline-word\s*\{[^}]*opacity\s*:\s*0')

    def test_rejected_redesign_benefit_cards_are_not_in_the_restored_page(self):
        self.assertNotIn("landing-benefit-card", HTML)
        self.assertNotIn("landing-benefits", HTML)


    def test_service_worker_revalidates_document_navigation(self):
        service_worker = (ROOT / "sw.js").read_text(encoding="utf-8")
        self.assertIn("request.mode === 'navigate'", service_worker)
        self.assertIn("fetch(request, { cache: 'no-store' })", service_worker)
        self.assertRegex(service_worker, r"payruxa-shell-v\\d+")

if __name__ == "__main__":
    unittest.main()
