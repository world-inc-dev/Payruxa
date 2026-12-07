import {
  AFRICA_COUNTRY_CURRENCIES,
  isAfricaCountryCode,
  isAfricaCountryCurrency,
  liveCollectionCountries,
} from "./country.ts";

Deno.test("Africa country currency mapping covers all rollout countries", () => {
  const expected = ["TZ", "KE", "RW", "BI", "NG", "GH", "SN", "CI", "ZM", "SL", "CD", "CM"];
  if (Object.keys(AFRICA_COUNTRY_CURRENCIES).sort().join(",") !== expected.sort().join(",")) {
    throw new Error("The Africa country currency map must match the rollout countries.");
  }
  if (isAfricaCountryCurrency("TZ", "TZS") !== true ||
      isAfricaCountryCurrency("CI", "XOF") !== true) {
    throw new Error("Expected valid country and currency pairs to pass.");
  }
});

Deno.test("country currency validation rejects mismatches and unsupported markets", () => {
  for (const [countryCode, currency] of [
    ["TZ", "KES"],
    ["UG", "UGX"],
    ["US", "USD"],
    ["KE", "USD"],
    ["INVALID", "KES"],
  ]) {
    if (isAfricaCountryCurrency(countryCode, currency)) {
      throw new Error(`Unexpectedly accepted ${countryCode}/${currency}.`);
    }
  }
    if (isAfricaCountryCode("UG") || isAfricaCountryCode("US") ||
        !isAfricaCountryCode("CI")) {
      throw new Error("Only configured non-Uganda Africa countries should be supported.");
    }
});

Deno.test("live collection allowlist fails closed and ignores unsupported codes", () => {
  if (liveCollectionCountries(undefined).size !== 0 ||
      liveCollectionCountries("").size !== 0) {
    throw new Error("An empty allowlist must not enable collection.");
  }
  const configured = liveCollectionCountries(" tz,KE,UG,US,KE,broken ");
  if (configured.size !== 2 || !configured.has("TZ") || !configured.has("KE") ||
      configured.has("UG") || configured.has("US")) {
    throw new Error("Only unique, supported Africa country codes should be allowed.");
  }
});
