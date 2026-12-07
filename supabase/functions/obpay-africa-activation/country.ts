export const AFRICA_COUNTRY_CURRENCIES: Readonly<Record<string, string>> = Object.freeze({
  TZ: "TZS",
  KE: "KES",
  RW: "RWF",
  BI: "BIF",
  NG: "NGN",
  GH: "GHS",
  SN: "XOF",
  CI: "XOF",
  ZM: "ZMW",
  SL: "SLE",
  CD: "CDF",
  CM: "XAF",
});

export function isAfricaCountryCode(countryCode: unknown): countryCode is string {
  if (typeof countryCode !== "string") return false;
  return Object.prototype.hasOwnProperty.call(
    AFRICA_COUNTRY_CURRENCIES,
    countryCode.trim().toUpperCase(),
  );
}

export function isAfricaCountryCurrency(countryCode: unknown, currency: unknown): boolean {
  if (!isAfricaCountryCode(countryCode) || typeof currency !== "string") return false;
  const code = countryCode.trim().toUpperCase();
  const configuredCurrency = currency.trim().toUpperCase();
  return AFRICA_COUNTRY_CURRENCIES[code] === configuredCurrency;
}

export function liveCollectionCountries(value: string | null | undefined): Set<string> {
  return new Set(
    (value || "")
      .split(",")
      .map((countryCode) => countryCode.trim().toUpperCase())
      .filter((countryCode) =>
        /^[A-Z]{2}$/.test(countryCode) &&
        Object.prototype.hasOwnProperty.call(AFRICA_COUNTRY_CURRENCIES, countryCode)
      ),
  );
}
