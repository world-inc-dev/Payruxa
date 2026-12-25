from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[1]
HTML = (ROOT / "index.html").read_text(encoding="utf-8")

class PublicLandingContractTests(unittest.TestCase):
    def setUp(self):
        self.start = HTML.index('<div class="public-landing" id="publicLanding">')
        self.end = HTML.index('<div class="landing-demo-modal"', self.start)
        self.landing = HTML[self.start:self.end]

    def test_hero_has_one_primary_signup_action(self):
        start = self.landing.index('<section class="landing-hero"')
        end = self.landing.index('</section>', start)
        hero = self.landing[start:end]
        self.assertEqual(hero.count('data-landing-auth="signup"'), 1)
        actions_start = hero.index('<div class="landing-hero-actions">')
        actions_end = hero.index("</div>", actions_start)
        actions = hero[actions_start:actions_end]
        self.assertNotIn("data-landing-demo", actions)
        self.assertNotIn('Explore the marketplace', hero)

    def test_benefits_section_has_three_cards(self):
        start = self.landing.index('<section class="landing-benefits"')
        end = self.landing.index("</section>", start)
        self.assertEqual(self.landing[start:end].count('class="landing-benefit-card"'), 3)

    def test_faq_has_eight_or_more_questions(self):
        start = self.landing.index('<section class="landing-faq"')
        end = self.landing.index('</section>', start)
        self.assertGreaterEqual(self.landing[start:end].count('<details>'), 8)

    def test_tagline_words_have_intersection_observer(self):
        self.assertIn('payruxa-tagline-reveal', self.landing)
        self.assertIn('new IntersectionObserver', HTML)
        self.assertIn('taglineObserver.observe(word)', HTML)

    def test_footer_has_no_duplicate_sign_in(self):
        start = self.landing.index('<footer class="landing-footer">')
        end = self.landing.index('</footer>', start)
        footer = self.landing[start:end]
        self.assertNotIn('data-landing-auth="login"', footer)
        self.assertIn('data-open-terms', footer)

    def test_member_shell_remains_authentication_scoped(self):
        self.assertIn('function showPublicLanding()', HTML)
        self.assertIn('function showDashboard()', HTML)
        self.assertIn("setPublicShellInert(true)", HTML)
        self.assertIn("setPublicShellInert(false)", HTML)

if __name__ == "__main__":
    unittest.main()
