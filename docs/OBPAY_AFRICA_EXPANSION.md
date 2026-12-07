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


## Development implementation status — 7 December 2026

Implemented on `feat/obpay-africa-expansion` and opened as draft PR #53:

- New `obpay-africa-activation` Edge Function: authenticated options, server-priced one-use quotes, ObPay collection, status checks and member-owned activation email dispatch.
- New `obpay-africa-webhook` Edge Function: HMAC-SHA256 signature verification, ObPay transaction-status re-check and Africa-only activation finalization.
- New `obpay-africa-admin` Edge Function: admin-role-only list/save API for country pricing, UGX referral commissions and live capability settings. Enabling activation collection requires explicit merchant-live confirmation. Member withdrawals are handled separately through the existing administrator review and manual-payment workflow.
- New SQL migration: country settings/pricing tables, candidate country metadata, strict non-Uganda attempt RPC, local-currency quote/attempt support, and an Africa-only finalization RPC.
- Member activation UI routes country code `UG` to the existing `activation-checkout`; non-Uganda profiles route to the new function. Uganda network selection remains MTN/Airtel; other configured countries show the generic Mobile Money option.
- CI Deno type-check, application JavaScript syntax check and admin portal checks passed on the latest PR head.

## Remaining before production

- The draft PR is not merged. No Supabase migration or Edge Function has been deployed.
- The admin API and administrator dashboard country settings tab are implemented.
- The migration calculates local fees from the regional base prices (East Africa UGX 19,500; other Africa UGX 20,500; international USD 10 when configured) and seeds L1/L2/L3 commissions of UGX 10,000 / 4,000 / 2,000 for all 12 African candidate countries. No country is enabled for live collection.
- Every country remains disabled for activation collections until ObPay confirms that the merchant account has the relevant live currency/network permissions.
- Automatic payouts are not part of the requirement. Member withdrawals use the existing admin-controlled workflow: review, approve/reject, administrator sends funds manually, then records the completed payment and transaction reference. No ObPay payout endpoint is required.
- Tanzania's supplied TZS guide is recorded, but the merchant's live TZS collection/payout permission still needs confirmation.
- End-to-end tests with ObPay live transactions and controlled amounts are still required after deployment approval.

**Safety boundary:** Do not deploy or merge this branch as production-ready until the remaining items above are resolved. Uganda's live checkout and webhook functions are not modified or redeployed by this branch.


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
