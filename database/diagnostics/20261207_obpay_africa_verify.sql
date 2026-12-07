-- Read-only verification for the 53-country ObPay Africa rollout.
-- This script reports configuration flags separately from provider approval.
-- It performs no INSERT, UPDATE, DELETE, or DDL.

with expected_countries(country_code, currency) as (
  values
    ('DZ','DZD'),('AO','AOA'),('BJ','XOF'),('BW','BWP'),('BF','XOF'),
    ('CV','CVE'),('CF','XAF'),('TD','XAF'),('KM','KMF'),('CG','XAF'),
    ('DJ','DJF'),('EG','EGP'),('GQ','XAF'),('ER','ERN'),('SZ','SZL'),
    ('ET','ETB'),('GA','XAF'),('GM','GMD'),('GN','GNF'),('GW','XOF'),
    ('LS','LSL'),('LR','LRD'),('LY','LYD'),('MG','MGA'),('MW','MWK'),
    ('ML','XOF'),('MR','MRU'),('MU','MUR'),('MA','MAD'),('MZ','MZN'),
    ('NA','NAD'),('NE','XOF'),('ST','STN'),('SC','SCR'),('SO','SOS'),
    ('ZA','ZAR'),('SS','SSP'),('SD','SDG'),('TG','XOF'),('TN','TND'),
    ('ZW','ZWG'),('TZ','TZS'),('KE','KES'),('RW','RWF'),('BI','BIF'),
    ('NG','NGN'),('GH','GHS'),('SN','XOF'),('CI','XOF'),('ZM','ZMW'),
    ('SL','SLE'),('CD','CDF'),('CM','XAF')
),
checks(check_name, passed, details) as (
  select
    'africa_catalog_has_exactly_53_expected_countries',
    (select count(*) = 53 from public.obpay_africa_country_settings)
      and not exists (
        select 1 from expected_countries e
        left join public.obpay_africa_country_settings a using (country_code)
        where a.country_code is null or upper(a.currency) <> e.currency
      )
      and not exists (
        select 1 from public.obpay_africa_country_settings a
        left join expected_countries e using (country_code)
        where e.country_code is null
      ),
    jsonb_build_object(
      'expected_count', 53,
      'actual_count', (select count(*) from public.obpay_africa_country_settings)
    )
  union all
  select
    'all_africa_countries_have_non_international_group',
    not exists (
      select 1
      from public.obpay_africa_country_settings a
      left join public.activation_country_group_map m using (country_code)
      where m.country_code is null or m.country_group = 'international'
    ),
    jsonb_build_object(
      'missing_group_map_count',
      (select count(*) from public.obpay_africa_country_settings a
       left join public.activation_country_group_map m using (country_code)
       where m.country_code is null),
      'international_group_count',
      (select count(*) from public.obpay_africa_country_settings a
       join public.activation_country_group_map m using (country_code)
       where m.country_group = 'international')
    )
  union all
  select
    'africa_collection_flags_enabled',
    not exists (
      select 1 from public.obpay_africa_country_settings
      where collection_enabled is distinct from true
    ),
    jsonb_build_object(
      'enabled_flag_count',
      (select count(*) from public.obpay_africa_country_settings where collection_enabled is true),
      'note', 'Configuration flag only; not proof of provider approval or live readiness.'
    )
  union all
  select
    'africa_merchant_confirmation_flags_present',
    not exists (
      select 1 from public.obpay_africa_country_settings
      where merchant_live_confirmed is distinct from true
    ),
    jsonb_build_object(
      'confirmed_flag_count',
      (select count(*) from public.obpay_africa_country_settings where merchant_live_confirmed is true),
      'note', 'Admin confirmation flag only; independently verify the merchant/provider evidence.'
    )
  union all
  select
    'africa_payouts_remain_disabled',
    not exists (
      select 1 from public.obpay_africa_country_settings
      where payout_enabled is distinct from false
    ),
    jsonb_build_object(
      'enabled_payout_count',
      (select count(*) from public.obpay_africa_country_settings where payout_enabled is true)
    )
  union all
  select
    'africa_phone_national_length_valid',
    not exists (
      select 1 from public.obpay_africa_country_settings
      where phone_national_length is null or phone_national_length < 1
    ),
    jsonb_build_object(
      'invalid_singular_length_count',
      (select count(*) from public.obpay_africa_country_settings
       where phone_national_length is null or phone_national_length < 1),
      'countries_without_optional_length_array',
      (select count(*) from public.obpay_africa_country_settings
       where phone_national_lengths is null or cardinality(phone_national_lengths) = 0)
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
    'attempt_country_group_constraint_allows_africa',
    exists (
      select 1 from pg_constraint
      where conrelid = 'public.activation_payment_attempts'::regclass
        and conname = 'activation_payment_attempts_country_group_check'
        and pg_get_constraintdef(oid) ilike '%africa%'
        and pg_get_constraintdef(oid) ilike '%international%'
    ),
    jsonb_build_object('constraint', 'activation_payment_attempts_country_group_check')
  union all
  select
    'disabled_global_duplicate_catalog_rows_reported',
    true,
    jsonb_build_object(
      'africa_codes_also_in_global_catalog',
      (select count(*)
       from public.obpay_africa_country_settings a
       join public.activation_global_country_settings g using (country_code)),
      'enabled_global_africa_rows',
      (select count(*)
       from public.obpay_africa_country_settings a
       join public.activation_global_country_settings g using (country_code)
       where g.enabled is true),
      'enabled_global_routes_for_africa',
      (select count(*)
       from public.obpay_africa_country_settings a
       join public.activation_global_payment_routes r using (country_code)
       where r.enabled is true),
      'note', 'Disabled catalog duplicates are retained for referential integrity; Africa checkout must route through the Africa function.'
    )
)
select check_name, passed, details
from checks
order by check_name;
