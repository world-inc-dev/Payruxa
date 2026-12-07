-- Read-only verification for the global activation-payment route schema.
with checks as (
  select
    'global_route_tables_exist'::text as check_name,
    to_regclass('public.activation_global_payment_providers') is not null
      and to_regclass('public.activation_global_country_settings') is not null
      and to_regclass('public.activation_global_activation_prices') is not null
      and to_regclass('public.activation_global_payment_routes') is not null
      and to_regclass('public.activation_payment_attempt_secure_data') is not null as passed,
    'Provider, country, price, route, and hosted-checkout private tables are present.'::text as detail
  union all
  select
    'currency_constraints_are_extensible',
    exists (
      select 1 from pg_constraint
       where conrelid = to_regclass('public.activation_payment_quotes')
         and conname = 'activation_payment_quotes_currency_check'
         and pg_get_constraintdef(oid) ilike '%[A-Z]{3}%'
    ) and exists (
      select 1 from pg_constraint
       where conrelid = to_regclass('public.activation_payment_attempts')
         and conname = 'activation_payment_attempts_currency_check'
         and pg_get_constraintdef(oid) ilike '%[A-Z]{3}%'
    ),
    'Quote and attempt records accept ISO-style three-letter currencies.'::text
  union all
  select
    'international_card_methods_supported',
    exists (
      select 1 from pg_constraint
       where conrelid = to_regclass('public.activation_payment_attempts')
         and conname = 'activation_payment_attempts_country_group_check'
         and pg_get_constraintdef(oid) ilike '%international%'
    ) and exists (
      select 1 from pg_constraint
       where conrelid = to_regclass('public.activation_payment_attempts')
         and conname = 'activation_payment_attempts_payment_method_check'
         and pg_get_constraintdef(oid) ilike '%card%'
    ) and exists (
      select 1 from pg_constraint
       where conrelid = to_regclass('public.activation_payment_quotes')
         and conname = 'activation_payment_quotes_payment_method_check'
         and pg_get_constraintdef(oid) ilike '%card%'
    ),
    'Shared quotes and attempts support international groups and card checkout.'::text
  union all
  select
    'global_tables_have_rls_and_no_member_grants',
    not exists (
      select 1
        from pg_class c
        join pg_namespace n on n.oid = c.relnamespace
       where n.nspname = 'public'
         and c.relname in (
           'activation_global_payment_providers',
           'activation_global_country_settings',
           'activation_global_activation_prices',
           'activation_global_payment_routes',
           'activation_payment_attempt_secure_data'
         )
         and (not c.relrowsecurity
           or has_table_privilege('anon', c.oid, 'SELECT')
           or has_table_privilege('authenticated', c.oid, 'SELECT')
           or has_table_privilege('anon', c.oid, 'INSERT')
           or has_table_privilege('authenticated', c.oid, 'INSERT'))
    ),
    'Configuration and hosted-checkout URLs are service-role-only and protected by RLS.'::text
  union all
  select
    'configured_attempt_rpc_service_role_only',
    to_regprocedure('public.create_configured_activation_attempt(uuid,uuid,text)') is not null
      and has_function_privilege(
        'service_role',
        to_regprocedure('public.create_configured_activation_attempt(uuid,uuid,text)'),
        'EXECUTE'
      )
      and not has_function_privilege(
        'authenticated',
        to_regprocedure('public.create_configured_activation_attempt(uuid,uuid,text)'),
        'EXECUTE'
      ),
    'Only the trusted payment service can create configured activation attempts.'::text
  union all
  select
    'obpay_provider_seed_is_disabled_and_uses_secret_names',
    exists (
      select 1 from public.activation_global_payment_providers
       where provider_code = 'obpay'
         and enabled = false
         and secret_name = 'OBPAY_SECRET_KEY'
         and webhook_secret_name = 'OBPAY_WEBHOOK_SECRET'
    ),
    'ObPay global routing is disabled; only secret names are stored.'::text
  union all
  select
    'no_enabled_route_without_all_gates',
    not exists (
      select 1
        from public.activation_global_payment_routes r
        left join public.activation_global_payment_providers p
          on p.provider_code = r.provider_code
        left join public.activation_global_country_settings c
          on c.country_code = r.country_code and c.currency = r.currency
       where r.enabled
         and (
           p.provider_code is null or p.enabled is not true or p.adapter <> 'obpay'
           or coalesce(array_length(p.webhook_event_names, 1), 0) = 0
           or c.enabled is not true
           or c.is_default is not true
           or c.merchant_approval_reference is null or c.merchant_approved_at is null
           or r.merchant_approved is not true
           or r.merchant_approval_reference is null or r.merchant_approved_at is null
           or r.live_tested is not true
           or r.live_test_reference is null or r.live_tested_at is null or r.live_tested_by is null
           or (r.payment_method = 'card' and (
             r.hosted_checkout is not true
             or coalesce(array_length(p.checkout_hosts, 1), 0) = 0
           ))
           or (r.payment_method = 'mobile_money' and (
             r.network_code is null or r.provider_network_code is null
             or p.mobile_network_parameter is null
           ))
         )
    ),
    'Any enabled route has complete country, provider, approval, webhook, and live-test configuration.'::text
  union all
  select
    'no_global_routes_enabled_by_default',
    not exists (
      select 1 from public.activation_global_payment_routes where enabled
    ),
    'The migration must not enable a country payment route.'::text
)
select check_name, passed, detail
from checks
order by check_name;
