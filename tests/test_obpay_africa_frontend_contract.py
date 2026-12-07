import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
HTML = (ROOT / "index.html").read_text(encoding="utf-8")


class ObPayAfricaFrontendContractTests(unittest.TestCase):
    def test_uganda_and_non_uganda_checkout_routes_remain_separate(self):
        self.assertIn(
            "countryCode==='UG'?'activation-checkout':'obpay-africa-activation'",
            HTML,
        )

    def test_disabled_payment_methods_are_not_rendered_in_the_selector(self):
        start = HTML.index("function renderActivationChannels(){")
        end = HTML.index("function renderActivationInstructions(", start)
        render = HTML[start:end]
        self.assertIn("const availableOptions=options.filter(option=>option.enabled);", render)
        self.assertIn("availableOptions.forEach(option=>{", render)
        self.assertNotIn("options.forEach(option=>{", render)

    def test_activation_ui_has_pending_and_terminal_payment_messages(self):
        self.assertIn("Approve the payment prompt on your phone.", HTML)
        self.assertIn("The payment was not completed. Continue with activation to try again.", HTML)
        self.assertRegex(HTML, r"if\(status==='verified'\)\{")


if __name__ == "__main__":
    unittest.main()
