-- Additive, review-only expansion for the 41 remaining non-Uganda African markets.
-- Do not apply to production until reviewed and authorized. No candidate market is enabled.

alter table public.obpay_africa_country_settings
  add column if not exists phone_national_lengths integer[];

do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conrelid = 'public.obpay_africa_country_settings'::regclass
      and conname = 'obpay_africa_phone_national_lengths_check'
  ) then
    alter table public.obpay_africa_country_settings
      add constraint obpay_africa_phone_national_lengths_check
      check (
        phone_national_lengths is null
        or (
          cardinality(phone_national_lengths) between 1 and 6
          and array_position(phone_national_lengths, null) is null
          and phone_national_lengths <@ array[5,6,7,8,9,10,11,12]
        )
      );
  end if;
end
$$;

-- Existing markets keep their original exact-length behavior; new markets accept
-- mobile-number national-length variants from libphonenumber-js 1.12.37 metadata.
-- Length metadata does not establish mobile-network support; all new markets remain gated off.
create or replace function public.obpay_africa_normalize_phone(
  p_country_code text,
  p_phone text
) returns text
language plpgsql
stable
set search_path = ''
as $$
declare
  v_cfg public.obpay_africa_country_settings%rowtype;
  v_digits text := regexp_replace(coalesce(p_phone, ''), '[^0-9]', '', 'g');
  v_national text;
  v_valid_lengths integer[];
begin
  select * into v_cfg
    from public.obpay_africa_country_settings
   where country_code = upper(btrim(coalesce(p_country_code, '')));
  if not found or v_cfg.country_code = 'UG' then
    raise exception 'Unsupported non-Uganda country.' using errcode = '22023';
  end if;

  v_valid_lengths := coalesce(v_cfg.phone_national_lengths, array[v_cfg.phone_national_length]);

  if left(v_digits, length(v_cfg.phone_country_prefix)) = v_cfg.phone_country_prefix then
    v_national := substring(v_digits from length(v_cfg.phone_country_prefix) + 1);
    v_national := regexp_replace(v_national, '^0', '');
    if length(v_national) = any(v_valid_lengths) then
      return v_cfg.phone_country_prefix || v_national;
    end if;
  end if;

  v_national := regexp_replace(v_digits, '^0', '');
  if length(v_national) = any(v_valid_lengths) then
    return v_cfg.phone_country_prefix || v_national;
  end if;

  raise exception 'Enter a valid phone number for the selected country.' using errcode = '22023';
end;
$$;

revoke all on function public.obpay_africa_normalize_phone(text,text) from public, anon, authenticated;
grant execute on function public.obpay_africa_normalize_phone(text,text) to service_role;

insert into public.obpay_africa_country_settings
  (country_code, country_name, currency, pricing_region, phone_country_prefix,
   phone_national_length, phone_national_lengths)
values
  ('DZ','Algeria','DZD','other_africa','213',9,array[9]),
  ('AO','Angola','AOA','other_africa','244',9,array[9]),
  ('BJ','Benin','XOF','other_africa','229',10,array[10]),
  ('BW','Botswana','BWP','other_africa','267',8,array[8]),
  ('BF','Burkina Faso','XOF','other_africa','226',8,array[8]),
  ('CV','Cabo Verde','CVE','other_africa','238',7,array[7]),
  ('CF','Central African Republic','XAF','other_africa','236',8,array[8]),
  ('TD','Chad','XAF','other_africa','235',8,array[8]),
  ('KM','Comoros','KMF','other_africa','269',7,array[7]),
  ('CG','Republic of the Congo','XAF','other_africa','242',9,array[9]),
  ('DJ','Djibouti','DJF','east_africa','253',8,array[8]),
  ('EG','Egypt','EGP','other_africa','20',10,array[10]),
  ('GQ','Equatorial Guinea','XAF','other_africa','240',9,array[9]),
  ('ER','Eritrea','ERN','east_africa','291',7,array[7]),
  ('SZ','Eswatini','SZL','other_africa','268',8,array[8,9]),
  ('ET','Ethiopia','ETB','east_africa','251',9,array[9]),
  ('GA','Gabon','XAF','other_africa','241',8,array[7,8]),
  ('GM','The Gambia','GMD','other_africa','220',7,array[7]),
  ('GN','Guinea','GNF','other_africa','224',9,array[9]),
  ('GW','Guinea-Bissau','XOF','other_africa','245',9,array[9]),
  ('LS','Lesotho','LSL','other_africa','266',8,array[8]),
  ('LR','Liberia','LRD','other_africa','231',9,array[7,9]),
  ('LY','Libya','LYD','other_africa','218',9,array[9]),
  ('MG','Madagascar','MGA','other_africa','261',9,array[9]),
  ('MW','Malawi','MWK','other_africa','265',9,array[9]),
  ('ML','Mali','XOF','other_africa','223',8,array[8]),
  ('MR','Mauritania','MRU','other_africa','222',8,array[8]),
  ('MU','Mauritius','MUR','other_africa','230',8,array[8]),
  ('MA','Morocco','MAD','other_africa','212',9,array[9]),
  ('MZ','Mozambique','MZN','other_africa','258',9,array[9]),
  ('NA','Namibia','NAD','other_africa','264',9,array[9]),
  ('NE','Niger','XOF','other_africa','227',8,array[8]),
  ('ST','Sao Tome and Principe','STN','other_africa','239',7,array[7]),
  ('SC','Seychelles','SCR','other_africa','248',7,array[7]),
  ('SO','Somalia','SOS','east_africa','252',9,array[7,8,9]),
  ('ZA','South Africa','ZAR','other_africa','27',9,array[5,6,7,8,9]),
  ('SS','South Sudan','SSP','east_africa','211',9,array[9]),
  ('SD','Sudan','SDG','east_africa','249',9,array[9]),
  ('TG','Togo','XOF','other_africa','228',8,array[8]),
  ('TN','Tunisia','TND','other_africa','216',8,array[8]),
  ('ZW','Zimbabwe','ZWG','other_africa','263',9,array[9])
on conflict (country_code) do nothing;

insert into public.obpay_africa_activation_prices
  (country_code, package_code, commission_l1_ugx, commission_l2_ugx, commission_l3_ugx)
values
  ('DZ','activation',10000,4000,2000),
  ('AO','activation',10000,4000,2000),
  ('BJ','activation',10000,4000,2000),
  ('BW','activation',10000,4000,2000),
  ('BF','activation',10000,4000,2000),
  ('CV','activation',10000,4000,2000),
  ('CF','activation',10000,4000,2000),
  ('TD','activation',10000,4000,2000),
  ('KM','activation',10000,4000,2000),
  ('CG','activation',10000,4000,2000),
  ('DJ','activation',10000,4000,2000),
  ('EG','activation',10000,4000,2000),
  ('GQ','activation',10000,4000,2000),
  ('ER','activation',10000,4000,2000),
  ('SZ','activation',10000,4000,2000),
  ('ET','activation',10000,4000,2000),
  ('GA','activation',10000,4000,2000),
  ('GM','activation',10000,4000,2000),
  ('GN','activation',10000,4000,2000),
  ('GW','activation',10000,4000,2000),
  ('LS','activation',10000,4000,2000),
  ('LR','activation',10000,4000,2000),
  ('LY','activation',10000,4000,2000),
  ('MG','activation',10000,4000,2000),
  ('MW','activation',10000,4000,2000),
  ('ML','activation',10000,4000,2000),
  ('MR','activation',10000,4000,2000),
  ('MU','activation',10000,4000,2000),
  ('MA','activation',10000,4000,2000),
  ('MZ','activation',10000,4000,2000),
  ('NA','activation',10000,4000,2000),
  ('NE','activation',10000,4000,2000),
  ('ST','activation',10000,4000,2000),
  ('SC','activation',10000,4000,2000),
  ('SO','activation',10000,4000,2000),
  ('ZA','activation',10000,4000,2000),
  ('SS','activation',10000,4000,2000),
  ('SD','activation',10000,4000,2000),
  ('TG','activation',10000,4000,2000),
  ('TN','activation',10000,4000,2000),
  ('ZW','activation',10000,4000,2000)
on conflict (country_code, package_code) do nothing;

alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_currency_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF',
    'DZD','AOA','BWP','CVE','KMF','DJF','EGP','ERN','SZL','ETB','GMD','GNF','LSL',
    'LRD','LYD','MGA','MWK','MRU','MUR','MAD','MZN','NAD','STN','SCR','SOS','ZAR',
    'SSP','SDG','TND','ZWG'
  ]));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_currency_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF',
    'DZD','AOA','BWP','CVE','KMF','DJF','EGP','ERN','SZL','ETB','GMD','GNF','LSL',
    'LRD','LYD','MGA','MWK','MRU','MUR','MAD','MZN','NAD','STN','SCR','SOS','ZAR',
    'SSP','SDG','TND','ZWG'
  ]));
