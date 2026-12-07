export const AFRICA_COUNTRY_CURRENCIES: Readonly<Record<string, string>> =
  Object.freeze({
    DZ: "DZD",
    AO: "AOA",
    BJ: "XOF",
    BW: "BWP",
    BF: "XOF",
    CV: "CVE",
    CF: "XAF",
    TD: "XAF",
    KM: "KMF",
    CG: "XAF",
    DJ: "DJF",
    EG: "EGP",
    GQ: "XAF",
    ER: "ERN",
    SZ: "SZL",
    ET: "ETB",
    GA: "XAF",
    GM: "GMD",
    GN: "GNF",
    GW: "XOF",
    LS: "LSL",
    LR: "LRD",
    LY: "LYD",
    MG: "MGA",
    MW: "MWK",
    ML: "XOF",
    MR: "MRU",
    MU: "MUR",
    MA: "MAD",
    MZ: "MZN",
    NA: "NAD",
    NE: "XOF",
    ST: "STN",
    SC: "SCR",
    SO: "SOS",
    ZA: "ZAR",
    SS: "SSP",
    SD: "SDG",
    TG: "XOF",
    TN: "TND",
    ZW: "ZWG",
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

export function isAfricaCountryCode(
  countryCode: unknown,
): countryCode is string {
  if (typeof countryCode !== "string") return false;
  return Object.prototype.hasOwnProperty.call(
    AFRICA_COUNTRY_CURRENCIES,
    countryCode.trim().toUpperCase(),
  );
}

export function isAfricaCountryCurrency(
  countryCode: unknown,
  currency: unknown,
): boolean {
  if (!isAfricaCountryCode(countryCode) || typeof currency !== "string") {
    return false;
  }
  const code = countryCode.trim().toUpperCase();
  const configuredCurrency = currency.trim().toUpperCase();
  return AFRICA_COUNTRY_CURRENCIES[code] === configuredCurrency;
}

export function liveCollectionCountries(
  value: string | null | undefined,
): Set<string> {
  return new Set(
    (value || "")
      .split(",")
      .map((countryCode) => countryCode.trim().toUpperCase())
      .filter((countryCode) =>
        /^[A-Z]{2}$/.test(countryCode) &&
        Object.prototype.hasOwnProperty.call(
          AFRICA_COUNTRY_CURRENCIES,
          countryCode,
        )
      ),
  );
}
