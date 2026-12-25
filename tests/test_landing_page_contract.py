from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
HTML = (ROOT / "index.html").read_text(encoding="utf-8")

class PublicLandingContractTests(unittest.TestCase):
    def setUp(self):
        self.start = HTML.index('<div class="public-landing px-fresh-landing" id="publicLanding">')
        self.end = HTML.index('<div class="landing-demo-modal"', self.start)
        self.landing = HTML[self.start:self.end]

    def test_hero_has_one_primary_signup_action(self):
        start = self.landing.index('<section class="px-hero"')
        end = self.landing.index('</section>', start)
        hero = self.landing[start:end]
        self.assertEqual(hero.count('data-landing-auth="signup"'), 1)
        self.assertIn('id="pxHeroTitle"', hero)
        self.assertNotIn('data-landing-demo', hero)

    def test_benefits_section_has_four_outcomes(self):
        start = self.landing.index('<section class="px-section px-benefits"')
        end = self.landing.index('</section>', start)
        self.assertEqual(self.landing[start:end].count('class="px-benefit px-reveal"'), 4)

    def test_tagline_is_a_separate_two_line_reveal(self):
        self.assertIn('id="pxWordReveal"', self.landing)
        self.assertIn('Explore new possibilities.<br>Make every next step count.', self.landing)
        self.assertIn('new IntersectionObserver', HTML)
        self.assertIn('wordObserver.observe(span)', HTML)

    def test_faq_has_nine_questions(self):
        start = self.landing.index('<section class="px-section px-faq"')
        end = self.landing.index('</section>', start)
        self.assertEqual(self.landing[start:end].count('<details class="px-faq-item">'), 9)

    def test_footer_has_legal_links_and_no_duplicate_sign_in(self):
        start = self.landing.index('<footer class="px-footer">')
        end = self.landing.index('</footer>', start)
        footer = self.landing[start:end]
        self.assertNotIn('data-landing-auth="login"', footer)
        self.assertIn('href="./privacy.html"', footer)
        self.assertIn('data-open-terms', footer)

    def test_fresh_mobile_navigation_and_accessibility_are_present(self):
        self.assertIn('id="pxFreshMenuToggle"', self.landing)
        self.assertIn('aria-expanded="false"', self.landing)
        self.assertIn('class="px-skip-link"', self.landing)
        self.assertIn('prefers-reduced-motion:reduce', HTML)


    def test_original_activity_catalogue_is_preserved(self):
        start = self.landing.index('<section class="px-section landing-features"')
        end = self.landing.index('</section>', start)
        activities = self.landing[start:end]
        expected = [
            "Like &amp; earn",
            "Comment &amp; earn",
            "Watch and answer",
            "Create an original sponsored post",
            "Sponsored ads and tasks",
            "TikTok and YouTube video tasks",
            "Listen to short previews",
            "Put your maths to the test",
            "Play the colour challenge",
            "See what you know",
            "Chat with Foreign Members",
            "Tap Earnings",
        ]
        for activity in expected:
            self.assertIn(activity, activities)
        self.assertEqual(activities.count('class="landing-feature-card'), 12)
        self.assertNotIn("Training AI", activities)
        self.assertNotIn("Rate hotels", activities)
        self.assertNotIn("Rate places", activities)

    def test_activity_filters_and_light_contrast_are_present(self):
        self.assertIn('id="pxActivities"', self.landing)
        self.assertIn('payruxa-restored-activity-filters', HTML)
        self.assertIn('--px-bg:#F3F5F3', HTML)
        self.assertIn('Activities are editorial rows, not individual cards.', HTML)
        self.assertIn('grid-template-columns:76px minmax(0,1fr)', HTML)
        self.assertIn('background:#E9EFEB!important', HTML)
        self.assertIn('background:transparent!important;box-shadow:none!important;transform:none!important', HTML)

    def test_foreign_chat_uses_only_real_live_registered_members(self):
        self.assertIn('Chat with Foreign Members', self.landing)
        self.assertIn('Sign in to view live members', self.landing)
        self.assertIn('function renderForeignDirectory()', HTML)
        self.assertIn('globalChatPresence.presenceState()', HTML)
        self.assertIn("from('member_public_profiles')", HTML)
        self.assertIn('ownCountry', HTML)
        self.assertIn('html body #dashboard #globalChat', HTML)
        self.assertIn('#landingDemoModal .demo-community,#landingDemoModal .landing-demo-chat-panel{display:none!important}', HTML)

    def test_member_shell_remains_authentication_scoped(self):
        self.assertIn('function showPublicLanding()', HTML)
        self.assertIn('function showDashboard()', HTML)
        self.assertIn('setPublicShellInert(true)', HTML)
        self.assertIn('setPublicShellInert(false)', HTML)

if __name__ == "__main__":
    unittest.main()
