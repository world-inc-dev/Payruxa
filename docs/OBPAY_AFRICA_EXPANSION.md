# ObPay Africa Expansion — Implementation Plan

## Non-negotiable protection boundary

Uganda (country code `UG`) is already live and must remain unchanged.

- Do not change Uganda's `activation-checkout` request/response behavior.
- Do not change Uganda's enabled `UGX` MTN or Airtel channel rows.
- Do not change Uganda activation pricing, commissions, existing payment attempts, webhook handling, or secrets.
- Do not use a shared migration or configuration update that rewrites Uganda rows.
- Any future code change must route Uganda through the existing path and route only non-Uganda countries through the new path.

## Verified current state (7 December 2026)

- Payruxa repository: `world-inc-dev/Payruxa`, default branch `main`.
- Primary Supabase project: `pihesnxftmrzmsoikvfz`.
- Live Edge Functions: `activation-checkout` v30 and `obpay-webhook` v17.
- `activation-checkout` resolves the member's country from `profiles.country_code`, then reads `activation_country_group_map` and `activation_package_prices`.
- The checkout currently exposes automatic `mobile_money` only for Uganda, and returns an error for non-Uganda users selecting that method.
- Current country-group package prices use UGX for Uganda/East Africa/Other Africa and USD for International. They are not yet country-specific local-currency prices.
- The only enabled activation payment channels currently present are Uganda UGX Airtel Money and MTN Mobile Money.
- The database activation attempt function currently blocks country groups outside Uganda/East Africa and restricts generic automatic routing to Uganda.
- Existing activation status processing and webhook verification already compare the exact quoted amount and currency and use idempotent activation processing. The webhook can be reused for new activation references if the new checkout uses the existing collection event contract.

## Target architecture

Create an additive non-Uganda payment path. Keep the current Uganda path intact.

1. Add a country-level ObPay capability/configuration table. Store ISO country code, currency, collection enabled flag, payout enabled flag, accepted payment mode, phone format, payout minimum and provider/network fee information. Default all new country capabilities to disabled.
2. Add country-level pricing-region and commission configuration. Calculate the local activation amount at quote time from the regional base and a fresh FX rate; snapshot both local and pricing-base FX inputs. Store L1/L2/L3 commissions in UGX. Do not infer a country price from an API example amount.
3. Add a service-role-only RPC to create non-Uganda activation attempts. It must verify the signed-in profile country, country capability, quote country/currency/amount, registered phone, expiry, one-time use and no existing activation/attempt. It must explicitly reject `UG`.
4. Add a separate non-Uganda checkout Edge Function for quote/collect operations. It must use server-side ObPay secrets, unique references, bounded requests/timeouts, and the same ObPay `/collect` endpoint. It must never process Uganda profiles.
5. Reuse the existing signed `obpay-webhook` and existing exact transaction-status verification only after confirming the new reference format routes to the activation processor. Do not alter payout routing or Uganda webhook code for this rollout.
6. Update the member activation UI to render server-configured country methods and call the new function only for non-Uganda users. Preserve the current MTN/Airtel UI and function calls for Uganda.
7. Add automated tests for country routing, Uganda exclusion, amount/currency mismatch, duplicate callbacks, pending/failed transactions, phone formats and disabled-country behavior.
8. Deploy non-Uganda functions and database changes only after code review, CI checks, merchant capability confirmation and a small controlled live test.

## Tanzania guide received

Tanzania uses TZS whole-shilling amounts, international phone format `255` followed by nine digits (local format may also be accepted), `POST /collect`, and `POST /payouts` with `network: "mobile_money"`. The guide states a TSh 10,000 payout minimum and a 5.5% network charge plus ObPay service fee, but explicitly says the minimum and fees must be read live and may change.

The example amount in the guide is an API example, not Payruxa's activation price. The TZS merchant collection/payout channels and live permissions still need confirmation before enabling Tanzania.

## Public market verification

The current ObPay public website lists local-currency markets for GHS, UGX, KES, RWF, NGN, XOF, ZMW, SLE, CDF and XAF. It describes availability as destination-dependent. TZS is not shown in that public market list, although the merchant guide supplied for this project describes TZS collection and payout endpoints. Treat Tanzania as pending merchant-account confirmation rather than assume the public market list or the supplied guide alone proves this account is enabled.

## Rollout scope

Build a reusable adapter for non-Uganda African countries, then enable each country only when ObPay confirms its live currency, collection networks, payout networks, phone rules, limits and merchant permissions. Kenya, Rwanda, Nigeria, Tanzania and Burundi are candidate rollout countries; they are not to be marked live merely because a currency or country is listed.

No production database, Edge Function, payment setting, secret, or Uganda configuration is changed by this planning branch.


## Merged implementation and production boundary — 7 December 2026

The original Africa implementation was merged into `main` by PR #53 at commit
`259a21dafcf022344aac4dcf54017f3975c79c37`. A follow-up review branch adds:

- Exact `AF-OBP-<32 uppercase hex>` reference validation, HMAC signature tests, and exact matching of ObPay's status, amount, currency, type and reference before processing.
- An explicit server-side allowlist of the 12 candidate country/currency pairs. Unsupported countries and mismatched currencies fail closed; an empty provider allowlist enables no collections.
- A compatibility correction retaining `international` in the shared activation-attempt country-group constraint.
- A read-only database verification query at `../database/diagnostics/20261207_obpay_africa_verify.sql`. It reports the Africa rows, disabled collection/payout settings, Uganda exclusion, RPC grants/RLS and the installed shared constraint. It does not modify data or schema.

The merged frontend routes only Uganda to `activation-checkout` and keeps the existing Uganda MTN/Airtel UI. Supported non-Uganda profiles use the Africa function, which displays a Mobile Money option only when both the country setting and server-side provider allowlist permit it. The Africa webhook is public at the platform gateway (`verify_jwt = false`) and performs its own HMAC verification; checkout and admin retain JWT verification and enforce user/admin authorization in-function.

The project owner reports that the Africa migration was applied manually, all 12 rows exist, and `collection_enabled` is false for every row. This work has not connected to the project database to independently verify that report. Do not rerun the migration. Run the read-only verification query and review every result before any production change. The migration source now preserves `international`; because it was already applied, the verification result must be checked for whether the installed constraint includes it. If not, prepare and review a narrowly scoped corrective migration separately rather than rerunning the original.

## Remaining before production

- Review and merge the hardening branch/PR.
- Obtain written merchant confirmation for each exact country, currency, and mobile-money network. Do not populate `OBPAY_LIVE_COLLECTION_COUNTRIES` before that approval and a controlled authorized test.
- Run the read-only database verification query and investigate any failed check. Do not modify Uganda records or enable countries.
- Production Edge Function deployment, production secrets/settings changes, database corrections, and live payment tests are not part of this code work. They require authorization by the adult responsible for the merchant account.
- Automatic card payments and payouts are outside this phase. Member withdrawals remain under the existing administrator review/manual-payment workflow.

Uganda's `activation-checkout` and `obpay-webhook` implementations were not changed or redeployed.


## Regional pricing implementation update

The non-Uganda checkout now calculates the local-currency collection amount at quote time:

- East Africa region: UGX 19,500 base.
- Other Africa region: UGX 20,500 base.
- International region: USD 10 base, converted through the current USD-to-UGX and local-currency-to-UGX rates.
- The local whole-unit amount, UGX accounting equivalent, exchange rate and rate timestamp are stored in the one-use quote. The amount sent to ObPay is the exact quoted local amount.
- The admin settings screen selects a pricing region rather than entering a stale local-currency fee. UGX referral commissions remain separately configurable.
- A quote is refused if the configured commissions exceed the resulting UGX accounting value.

This code change does not confirm ObPay merchant permissions and does not enable any country automatically. International countries must first be added to the country settings table with correct currency and phone metadata before this region can be used for them.


## Mandatory server-side live collection allowlist

The Africa admin checkbox is not proof of provider authorization. Both the admin API and member checkout now require the country code to be present in the server-side Supabase Edge Function secret `OBPAY_LIVE_COLLECTION_COUNTRIES` (comma-separated ISO country codes). It is intentionally unset by default, so no non-Uganda market can initiate a collection until ObPay has confirmed the exact merchant account, country, currency and mobile-money network in writing. The same allowlist is enforced again immediately before collection.

ObPay's current public connected-market list names UGX, KES, RWF, NGN, GHS, XOF, ZMW, SLE, CDF and XAF. It does not list TZS or BIF. Its USD wallet is described as card/crypto rather than local mobile-money. Therefore Tanzania (TZS), Burundi (BIF) and any USD mobile-money route must remain unavailable unless ObPay explicitly confirms and enables the relevant collection corridor for this merchant account. A listed currency alone does not establish that the merchant has collection permission.

Do not populate the allowlist from the candidate-country list. Populate it only from written ObPay merchant confirmation and successful controlled collection tests. This is a deliberate fail-closed production control.
