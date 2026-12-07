-- Read-only verification after the reviewed remaining-country patch is applied.
-- Existing 12 markets are expected to remain enabled; all 41 added markets must be disabled.
with expected_countries(country_code, currency) as (
  values
    ('DZ','DZD'),('AO','AOA'),('BJ','XOF'),('BW','BWP'),('BF','XOF'),('CV','CVE'),
    ('CF','XAF'),('TD','XAF'),('KM','KMF'),('CG','XAF'),('DJ','DJF'),('EG','EGP'),
    ('GQ','XAF'),('ER','ERN'),('SZ','SZL'),('ET','ETB'),('GA','XAF'),('GM','GMD'),
    ('GN','GNF'),('GW','XOF'),('LS','LSL'),('LR','LRD'),('LY','LYD'),('MG','MGA'),
    ('MW','MWK'),('ML','XOF'),('MR','MRU'),('MU','MUR'),('MA','MAD'),('MZ','MZN'),
    ('NA','NAD'),('NE','XOF'),('ST','STN'),('SC','SCR'),('SO','SOS'),('ZA','ZAR'),
    ('SS','SSP'),('SD','SDG'),('TG','XOF'),('TN','TND'),('ZW','ZWG'),
    ('TZ','TZS'),('KE','KES'),('RW','RWF'),('BI','BIF'),('NG','NGN'),('GH','GHS'),
    ('SN','XOF'),('CI','XOF'),('ZM','ZMW'),('SL','SLE'),('CD','CDF'),('CM','XAF')
),
new_countries(country_code) as (
  values
    ('DZ'),('AO'),('BJ'),('BW'),('BF'),('CV'),('CF'),('TD'),('KM'),('CG'),
    ('DJ'),('EG'),('GQ'),('ER'),('SZ'),('ET'),('GA'),('GM'),('GN'),('GW'),
    ('LS'),('LR'),('LY'),('MG'),('MW'),('ML'),('MR'),('MU'),('MA'),('MZ'),
    ('NA'),('NE'),('ST'),('SC'),('SO'),('ZA'),('SS'),('SD'),('TG'),('TN'),('ZW')
),
checks(check_name, passed, details) as (
  select
    'all_53_country_currency_pairs_match',
    (select count(*) = 53 from public.obpay_africa_country_settings)
      and not exists (
        select 1 from expected_countries e
        left join public.obpay_africa_country_settings c using (country_code)
        where c.country_code is null or c.currency <> e.currency
      ),
    jsonb_build_object(
      'expected_count', 53,
      'actual_count', (select count(*) from public.obpay_africa_country_settings)
    )
  union all
  select
    'new_markets_remain_disabled',
    not exists (
      select 1 from new_countries n
      join public.obpay_africa_country_settings c using (country_code)
      where c.collection_enabled is distinct from false
         or c.payout_enabled is distinct from false
         or c.merchant_live_confirmed is distinct from false
         or c.payment_method <> 'mobile_money'
         or c.phone_national_lengths is null
    ),
    jsonb_build_object('new_market_count', (select count(*) from new_countries))
  union all
  select
    'original_12_market_settings_preserved',
    not exists (
      select 1 from (values
        ('TZ','TZS'),('KE','KES'),('RW','RWF'),('BI','BIF'),('NG','NGN'),('GH','GHS'),
        ('SN','XOF'),('CI','XOF'),('ZM','ZMW'),('SL','SLE'),('CD','CDF'),('CM','XAF')
      ) as original(country_code, currency)
      left join public.obpay_africa_country_settings c using (country_code)
      where c.country_code is null or c.currency <> original.currency
         or c.collection_enabled is distinct from true
         or c.merchant_live_confirmed is distinct from true
         or c.payout_enabled is distinct from false
    ),
    jsonb_build_object('original_market_count', 12)
  union all
  select
    'activation_prices_exist_for_all_markets',
    not exists (
      select 1 from expected_countries e
      left join public.obpay_africa_activation_prices p
        on p.country_code = e.country_code and p.package_code = 'activation'
      where p.country_code is null
         or p.commission_l1_ugx <> 10000
         or p.commission_l2_ugx <> 4000
         or p.commission_l3_ugx <> 2000
    ),
    jsonb_build_object('expected_price_rows', 53)
  union all
  select
    'uganda_not_in_africa_settings',
    not exists (
      select 1 from public.obpay_africa_country_settings where country_code = 'UG'
    ),
    jsonb_build_object('uganda_rows', 0)
  union all
  select
    'currency_constraints_cover_all_market_currencies',
    not exists (
      select 1
      from (select distinct currency from expected_countries) e
      cross join (values
        ('activation_payment_quotes_currency_check'::text,
         'public.activation_payment_quotes'::regclass),
        ('activation_payment_attempts_currency_check'::text,
         'public.activation_payment_attempts'::regclass)
      ) expected_constraint(constraint_name, table_oid)
      left join pg_constraint c
        on c.conrelid = expected_constraint.table_oid
       and c.conname = expected_constraint.constraint_name
      where c.oid is null or position(quote_literal(e.currency) in pg_get_constraintdef(c.oid)) = 0
    ),
    jsonb_build_object('tables_checked', 2)
  union all
  select
    'normalizer_keeps_service_role_only_access',
    to_regprocedure('public.obpay_africa_normalize_phone(text,text)') is not null
      and coalesce(has_function_privilege(
        'service_role',
        to_regprocedure('public.obpay_africa_normalize_phone(text,text)'),
        'EXECUTE'
      ), false)
      and not coalesce(has_function_privilege(
        'anon',
        to_regprocedure('public.obpay_africa_normalize_phone(text,text)'),
        'EXECUTE'
      ), false)
      and not coalesce(has_function_privilege(
        'authenticated',
        to_regprocedure('public.obpay_africa_normalize_phone(text,text)'),
        'EXECUTE'
      ), false),
    jsonb_build_object('function', 'obpay_africa_normalize_phone(text,text)')
)
select check_name, passed, details
from checks
order by check_name;
