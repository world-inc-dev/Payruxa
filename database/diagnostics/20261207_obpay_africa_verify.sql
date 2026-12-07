-- Read-only verification for the already-applied ObPay Africa migration.
-- Returns check results only; this script performs no INSERT, UPDATE, or DDL.
with expected_countries(country_code, currency) as (
  values
    ('TZ', 'TZS'), ('KE', 'KES'), ('RW', 'RWF'), ('BI', 'BIF'),
    ('NG', 'NGN'), ('GH', 'GHS'), ('SN', 'XOF'), ('CI', 'XOF'),
    ('ZM', 'ZMW'), ('SL', 'SLE'), ('CD', 'CDF'), ('CM', 'XAF')
),
checks(check_name, passed, details) as (
  select
    'candidate_country_rows',
    (select count(*) = 12 from public.obpay_africa_country_settings)
      and not exists (
        select 1 from expected_countries e
        left join public.obpay_africa_country_settings c using (country_code)
        where c.country_code is null or c.currency <> e.currency
      ),
    jsonb_build_object(
      'expected_count', 12,
      'actual_count', (select count(*) from public.obpay_africa_country_settings)
    )
  union all
  select
    'collections_remain_disabled',
    not exists (
      select 1 from public.obpay_africa_country_settings
      where collection_enabled is distinct from false
    ),
    jsonb_build_object(
      'enabled_count',
      (select count(*) from public.obpay_africa_country_settings where collection_enabled is true)
    )
  union all
  select
    'payouts_remain_disabled',
    not exists (
      select 1 from public.obpay_africa_country_settings
      where payout_enabled is distinct from false
    ),
    jsonb_build_object(
      'enabled_count',
      (select count(*) from public.obpay_africa_country_settings where payout_enabled is true)
    )
  union all
  select
    'uganda_not_in_africa_settings',
    not exists (
      select 1 from public.obpay_africa_country_settings where country_code = 'UG'
    ),
    jsonb_build_object('uganda_rows', 0)
  union all
  select
    'required_africa_functions_exist',
    to_regprocedure('public.create_obpay_africa_activation_attempt(uuid,uuid,text)') is not null
      and to_regprocedure('public.process_obpay_africa_activation_status(text,text,numeric,text)') is not null
      and to_regprocedure('public.obpay_africa_normalize_phone(text,text)') is not null,
    jsonb_build_object('function_signatures_checked', 3)
  union all
  select
    'status_rpc_service_role_only',
    coalesce(has_function_privilege(
      'service_role',
      to_regprocedure('public.process_obpay_africa_activation_status(text,text,numeric,text)'),
      'EXECUTE'
    ), false)
      and not coalesce(has_function_privilege(
        'anon',
        to_regprocedure('public.process_obpay_africa_activation_status(text,text,numeric,text)'),
        'EXECUTE'
      ), false)
      and not coalesce(has_function_privilege(
        'authenticated',
        to_regprocedure('public.process_obpay_africa_activation_status(text,text,numeric,text)'),
        'EXECUTE'
      ), false),
    jsonb_build_object('checked_roles', jsonb_build_array('service_role', 'anon', 'authenticated'))
  union all
  select
    'africa_settings_rls_enabled',
    (
      select count(*) = 2
      from pg_class t
      join pg_namespace n on n.oid = t.relnamespace
      where n.nspname = 'public'
        and t.relname in ('obpay_africa_country_settings', 'obpay_africa_activation_prices')
        and t.relrowsecurity
    ),
    jsonb_build_object('tables_checked', 2)
  union all
  select
    'attempt_country_group_preserves_international',
    exists (
      select 1 from pg_constraint
      where conrelid = 'public.activation_payment_attempts'::regclass
        and conname = 'activation_payment_attempts_country_group_check'
        and pg_get_constraintdef(oid) ilike '%international%'
    ),
    jsonb_build_object('constraint', 'activation_payment_attempts_country_group_check')
)
select check_name, passed, details
from checks
order by check_name;
