import json
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
HTML = (ROOT / "index.html").read_text(encoding="utf-8")
COUNTRIES = json.loads((ROOT / "data" / "countries.json").read_text(encoding="utf-8"))


class ObPayAfricaFrontendContractTests(unittest.TestCase):
    def test_uganda_and_non_uganda_checkout_routes_remain_separate(self):
        self.assertIn(
            "countryCode==='UG'?'activation-checkout':'activation-international-checkout'",
            HTML,
        )

    def test_disabled_payment_methods_are_not_rendered_in_the_selector(self):
        start = HTML.index("function renderActivationChannels(){")
        end = HTML.index("function renderActivationInstructions(", start)
        render = HTML[start:end]
        self.assertIn("enabled:mobileRoutes.length>0", render)
        self.assertIn("enabled:cardRoutes.length>0", render)
        self.assertIn("options.filter(option=>option.enabled).forEach(option=>{", render)

    def test_global_routes_are_network_configured_and_cards_are_hosted(self):
        self.assertIn("Choose your Mobile Money network", HTML)
        self.assertIn("Secure hosted checkout", HTML)
        self.assertIn("Payruxa does not collect or store your card details.", HTML)
        self.assertIn("provider_route_id:routeId", HTML)

    def test_activation_ui_has_pending_and_terminal_payment_messages(self):
        self.assertIn("Approve the payment prompt on your phone.", HTML)
        self.assertIn("The payment was not completed. Continue with activation to try again.", HTML)
        self.assertRegex(HTML, r"if\(status==='verified'\)\{")

    def test_country_selector_includes_south_sudan_for_the_expanded_markets(self):
        countries_by_code = {country.get("code"): country for country in COUNTRIES}
        africa_codes = set(
            "DZ AO BJ BW BF CV CF TD KM CG DJ EG GQ ER SZ ET GA GM GN GW LS LR LY "
            "MG MW ML MR MU MA MZ NA NE ST SC SO ZA SS SD TG TN ZW TZ KE RW BI NG "
            "GH SN CI ZM SL CD CM UG".split()
        )
        self.assertTrue(africa_codes <= countries_by_code.keys())
        self.assertEqual(countries_by_code["SS"].get("dial"), "+211")


if __name__ == "__main__":
    unittest.main()
