# Global activation payment routing

## Scope and release status

The global checkout is configuration-driven for countries, currencies, prices, providers, and mobile-money networks. It offers only routes returned by the server after country/provider approval and live-test gates are satisfied. The migration seeds the 74 user-listed country/currency pairs with collection disabled; it does not seed prices, routes, provider event names, checkout domains, or mobile-network mappings.

Existing Uganda checkout and webhook functions are unchanged. Non-Uganda requests are routed by the server: African Mobile Money continues through the existing Africa activation function. Configured global card routes may be added to an African customer's choices without changing that Mobile Money path. An Africa card route is shown only when its separately approved global route, provider, hosted-checkout host, webhook event, and live-test gates are satisfied, and its configured activation price and currency exactly match the existing Africa Mobile Money price. Card quotes, collection, status checks, and notifications use the global flow; Africa Mobile Money quotes, collection, status checks, and notifications continue through the existing Africa function. Other countries use the global route tables.

This code does not establish worldwide provider coverage. The ObPay adapter is the only implemented provider adapter. A provider with a different API or signature contract needs a reviewed adapter implementation; country coverage and routes for an implemented adapter are database-configured rather than hardcoded into a country list.

## Fail-closed configuration

The `20261208_global_activation_payment_routes.sql` migration creates:

- `activation_global_country_settings`: the 74 candidate country/currency rows, all disabled until merchant approval is recorded.
- `activation_global_activation_prices`: local-currency activation fees and UGX referral commissions.
- `activation_global_payment_providers`: provider adapter, enabled state, permitted hosted-checkout hosts, event names, and provider field configuration. Secret values are not stored in these tables.
- `activation_global_payment_routes`: one configured route for each card method or mobile-money network, disabled until merchant approval and an authorized live test are recorded.
- `activation_payment_attempt_secure_data`: service-role-only storage for hosted checkout URLs.

Checkout requires all corresponding country, provider, and route gates to be enabled. A live route also requires non-empty approval and test references, timestamps, and an identified tester. Card routes require hosted checkout and an explicitly configured provider host. Mobile-money routes require both an internal network code and provider network code, plus the confirmed provider request-field name. There are no default-enabled global routes. African countries may use global routes only for explicitly configured Bank Card routes; their Mobile Money flow remains protected by the existing Africa integration.

The server derives country and currency from the authenticated profile and database settings. It does not accept a client-selected country, price, provider, or network as authoritative. Quote and attempt rows snapshot the selected route. Provider status is independently fetched and must match reference, collection type, payment method, amount, and currency before activation. Duplicate processing is idempotent.

## Provider details still required

Before any global ObPay route can be configured:

1. Retain the merchant's written country/currency/network approvals and record a reference for each enabled country and route.
2. Obtain and validate ObPay's real card-create response, including the hosted-checkout URL field and exact `payment_method` value.
3. Obtain ObPay's confirmed card webhook event name and signed event sample. Until configured, the webhook event allowlist is empty and card webhook events fail closed.
4. Confirm the ObPay mobile-money request field used to select a provider network. The global provider row intentionally leaves `mobile_network_parameter` unset.
5. Confirm the exact hosted checkout hostname(s), then configure only those hosts.
6. Conduct separately authorized, non-production integration tests. Do not mark a production route live-tested without approval for the test transaction.

Required Supabase secret names are `OBPAY_SECRET_KEY` and `OBPAY_WEBHOOK_SECRET`; this document does not include secret values. Existing Uganda and Africa integrations continue to use their existing configuration.

## Checks and diagnostics

Run the global route diagnostic after applying the schema migration. It is read-only and reports any missing constraints, missing RLS protection, unsafe provider configuration, or route that is enabled without all approval/test evidence. A zero route count is the expected initial result.

Local Edge Function tests cover hosted URL allowlisting, transaction matching, failure/cancellation mapping, exact-body webhook signatures, and event allowlisting. They do not call ObPay, move money, or prove provider acceptance.

## Reviewed deployment path

Do not run these commands as part of code review or merge. After review, migration approval, provider approvals, and authorized testing:

```powershell
supabase functions deploy activation-international-checkout --project-ref pihesnxftmrzmsoikvfz
supabase functions deploy activation-international-webhook --no-verify-jwt --project-ref pihesnxftmrzmsoikvfz
```

Apply the SQL migration through the project's reviewed migration process, then run `database/diagnostics/20261208_global_activation_payment_routes_verify.sql`. Configure approved route rows only after verifying the diagnostic and provider details. Do not deploy or alter `activation-checkout`, `obpay-webhook`, `obpay-africa-activation`, or `obpay-africa-webhook` for this change.
