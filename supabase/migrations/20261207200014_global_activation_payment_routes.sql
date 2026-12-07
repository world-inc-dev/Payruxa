begin;

create table if not exists public.activation_global_payment_providers (
  provider_code text primary key check (provider_code ~ '^[a-z][a-z0-9_-]{1,39}$'),
  display_name text not null,
  adapter text not null,
  enabled boolean not null default false,
  secret_name text not null check (secret_name = 'OBPAY_SECRET_KEY'),
  webhook_secret_name text check (
    webhook_secret_name is null or webhook_secret_name = 'OBPAY_WEBHOOK_SECRET'
  ),
  mobile_network_parameter text
    check (mobile_network_parameter is null or mobile_network_parameter ~ '^[a-z][a-z0-9_]{0,31}$'),
  checkout_hosts text[] not null default '{}',
  webhook_event_names text[] not null default '{}',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.activation_global_country_settings (
  country_code text not null check (country_code ~ '^[A-Z]{2}$' and country_code <> 'UG'),
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  country_name text not null,
  is_default boolean not null default true,
  enabled boolean not null default false,
  merchant_approval_reference text,
  merchant_approved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (country_code, currency),
  check ((merchant_approval_reference is null) = (merchant_approved_at is null))
);
create unique index if not exists activation_global_default_currency_unique_idx
  on public.activation_global_country_settings(country_code)
  where is_default;

insert into public.activation_global_country_settings
  (country_code, currency, country_name, enabled)
values
  ('TZ', 'TZS', 'Tanzania', false),
  ('KE', 'KES', 'Kenya', false),
  ('RW', 'RWF', 'Rwanda', false),
  ('BI', 'BIF', 'Burundi', false),
  ('NG', 'NGN', 'Nigeria', false),
  ('GH', 'GHS', 'Ghana', false),
  ('ZA', 'ZAR', 'South Africa', false),
  ('ZM', 'ZMW', 'Zambia', false),
  ('MW', 'MWK', 'Malawi', false),
  ('SN', 'XOF', 'Senegal', false),
  ('CI', 'XOF', 'Côte d''Ivoire', false),
  ('CM', 'XAF', 'Cameroon', false),
  ('CD', 'CDF', 'Democratic Republic of the Congo', false),
  ('SL', 'SLE', 'Sierra Leone', false),
  ('ET', 'ETB', 'Ethiopia', false),
  ('EG', 'EGP', 'Egypt', false),
  ('MA', 'MAD', 'Morocco', false),
  ('BW', 'BWP', 'Botswana', false),
  ('NA', 'NAD', 'Namibia', false),
  ('MZ', 'MZN', 'Mozambique', false),
  ('ZW', 'ZWG', 'Zimbabwe', false),
  ('LR', 'LRD', 'Liberia', false),
  ('TG', 'XOF', 'Togo', false),
  ('BJ', 'XOF', 'Benin', false),
  ('NE', 'XOF', 'Niger', false),
  ('BF', 'XOF', 'Burkina Faso', false),
  ('GA', 'XAF', 'Gabon', false),
  ('CG', 'XAF', 'Republic of the Congo', false),
  ('GN', 'GNF', 'Guinea', false),
  ('GM', 'GMD', 'Gambia', false),
  ('GB', 'GBP', 'United Kingdom', false),
  ('DE', 'EUR', 'Germany', false),
  ('FR', 'EUR', 'France', false),
  ('IT', 'EUR', 'Italy', false),
  ('ES', 'EUR', 'Spain', false),
  ('NL', 'EUR', 'Netherlands', false),
  ('BE', 'EUR', 'Belgium', false),
  ('IE', 'EUR', 'Ireland', false),
  ('PT', 'EUR', 'Portugal', false),
  ('CH', 'CHF', 'Switzerland', false),
  ('SE', 'SEK', 'Sweden', false),
  ('NO', 'NOK', 'Norway', false),
  ('DK', 'DKK', 'Denmark', false),
  ('PL', 'PLN', 'Poland', false),
  ('AT', 'EUR', 'Austria', false),
  ('US', 'USD', 'United States', false),
  ('CA', 'CAD', 'Canada', false),
  ('BR', 'BRL', 'Brazil', false),
  ('MX', 'MXN', 'Mexico', false),
  ('AR', 'ARS', 'Argentina', false),
  ('CO', 'COP', 'Colombia', false),
  ('CL', 'CLP', 'Chile', false),
  ('PE', 'PEN', 'Peru', false),
  ('JM', 'JMD', 'Jamaica', false),
  ('TT', 'TTD', 'Trinidad and Tobago', false),
  ('IN', 'INR', 'India', false),
  ('PK', 'PKR', 'Pakistan', false),
  ('BD', 'BDT', 'Bangladesh', false),
  ('ID', 'IDR', 'Indonesia', false),
  ('MY', 'MYR', 'Malaysia', false),
  ('SG', 'SGD', 'Singapore', false),
  ('PH', 'PHP', 'Philippines', false),
  ('TH', 'THB', 'Thailand', false),
  ('VN', 'VND', 'Vietnam', false),
  ('JP', 'JPY', 'Japan', false),
  ('KR', 'KRW', 'South Korea', false),
  ('SA', 'SAR', 'Saudi Arabia', false),
  ('AE', 'AED', 'United Arab Emirates', false),
  ('QA', 'QAR', 'Qatar', false),
  ('TR', 'TRY', 'Turkey', false),
  ('AU', 'AUD', 'Australia', false),
  ('NZ', 'NZD', 'New Zealand', false),
  ('FJ', 'FJD', 'Fiji', false),
  ('PG', 'PGK', 'Papua New Guinea', false)
on conflict (country_code, currency) do nothing;

create table if not exists public.activation_global_activation_prices (
  country_code text not null,
  currency text not null,
  package_code text not null check (package_code = 'activation'),
  fee_amount numeric(20,2) not null check (fee_amount > 0),
  commission_l1_ugx numeric(20,2) not null default 0 check (commission_l1_ugx >= 0),
  commission_l2_ugx numeric(20,2) not null default 0 check (commission_l2_ugx >= 0),
  commission_l3_ugx numeric(20,2) not null default 0 check (commission_l3_ugx >= 0),
  updated_at timestamptz not null default now(),
  primary key (country_code, currency, package_code),
  foreign key (country_code, currency)
    references public.activation_global_country_settings(country_code, currency)
    on delete cascade
);

create table if not exists public.activation_global_payment_routes (
  id uuid primary key default gen_random_uuid(),
  country_code text not null,
  currency text not null,
  provider_code text not null references public.activation_global_payment_providers(provider_code),
  payment_method text not null check (payment_method in ('mobile_money', 'card')),
  display_name text not null,
  network_code text,
  provider_network_code text,
  hosted_checkout boolean not null default false,
  enabled boolean not null default false,
  merchant_approved boolean not null default false,
  merchant_approval_reference text,
  merchant_approved_at timestamptz,
  live_tested boolean not null default false,
  live_test_reference text,
  live_tested_at timestamptz,
  live_tested_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  foreign key (country_code, currency)
    references public.activation_global_country_settings(country_code, currency)
    on delete cascade,
  check (
    (payment_method = 'mobile_money'
      and network_code is not null and length(btrim(network_code)) between 1 and 64
      and provider_network_code is not null and length(btrim(provider_network_code)) between 1 and 64
      and hosted_checkout = false)
    or
    (payment_method = 'card'
      and network_code is null and provider_network_code is null
      and hosted_checkout = true)
  ),
  check ((merchant_approval_reference is null) = (merchant_approved_at is null)),
  check ((live_test_reference is null) = (live_tested_at is null)),
  check ((live_tested_by is null) = (live_tested_at is null))
);

create unique index if not exists activation_global_mobile_route_unique_idx
  on public.activation_global_payment_routes(country_code, currency, provider_code, network_code)
  where payment_method = 'mobile_money';
create unique index if not exists activation_global_card_route_unique_idx
  on public.activation_global_payment_routes(country_code, currency, provider_code)
  where payment_method = 'card';
create index if not exists activation_global_routes_available_idx
  on public.activation_global_payment_routes(country_code, currency, enabled, payment_method);

create table if not exists public.activation_payment_attempt_secure_data (
  attempt_id uuid primary key
    references public.activation_payment_attempts(id) on delete cascade,
  checkout_url text not null check (length(checkout_url) between 1 and 2048),
  created_at timestamptz not null default now()
);

alter table public.activation_payment_quotes
  add column if not exists provider_route_id uuid
    references public.activation_global_payment_routes(id),
  add column if not exists network_code text;

alter table public.activation_payment_attempts
  add column if not exists provider_route_id uuid
    references public.activation_global_payment_routes(id),
  add column if not exists network_code text;

alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_currency_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_currency_check
  check (currency ~ '^[A-Z]{3}$');

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_currency_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_currency_check
  check (currency ~ '^[A-Z]{3}$');

alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_country_group_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_country_group_check
  check (country_group = any (array[
    'uganda', 'east_africa', 'other_africa', 'international', 'africa'
  ]));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_country_group_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_country_group_check
  check (country_group = any (array[
    'uganda', 'east_africa', 'other_africa', 'international', 'africa'
  ]));

alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_payment_method_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_payment_method_check
  check (payment_method = any (array[
    'mtn_mobile_money', 'airtel_money', 'mobile_money', 'bank_transfer', 'card'
  ]));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_payment_method_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_payment_method_check
  check (payment_method = any (array[
    'mtn_mobile_money', 'airtel_money', 'mobile_money', 'bank_transfer', 'card'
  ]));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_provider_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_provider_check
  check (provider ~ '^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$');
alter table public.activation_payment_attempts
  alter column payer_phone drop not null;

alter table public.activation_global_payment_providers enable row level security;
alter table public.activation_global_country_settings enable row level security;
alter table public.activation_global_activation_prices enable row level security;
alter table public.activation_global_payment_routes enable row level security;
alter table public.activation_payment_attempt_secure_data enable row level security;

revoke all on public.activation_global_payment_providers,
  public.activation_global_country_settings,
  public.activation_global_activation_prices,
  public.activation_global_payment_routes,
  public.activation_payment_attempt_secure_data
from public, anon, authenticated;
grant all on public.activation_global_payment_providers,
  public.activation_global_country_settings,
  public.activation_global_activation_prices,
  public.activation_global_payment_routes,
  public.activation_payment_attempt_secure_data
to service_role;

insert into public.activation_global_payment_providers
  (provider_code, display_name, adapter, enabled, secret_name, webhook_secret_name)
values
  ('obpay', 'ObPay', 'obpay', false, 'OBPAY_SECRET_KEY', 'OBPAY_WEBHOOK_SECRET')
on conflict (provider_code) do nothing;

create or replace function public.create_configured_activation_attempt(
  p_quote_id uuid,
  p_user_id uuid,
  p_payer_phone text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quote public.activation_payment_quotes%rowtype;
  v_attempt public.activation_payment_attempts%rowtype;
  v_profile public.profiles%rowtype;
  v_country public.activation_global_country_settings%rowtype;
  v_provider public.activation_global_payment_providers%rowtype;
  v_route public.activation_global_payment_routes%rowtype;
  v_reference text := 'GL-OBP-' || upper(replace(gen_random_uuid()::text, '-', ''));
  v_phone_digits text := regexp_replace(coalesce(p_payer_phone, ''), '[^0-9]', '', 'g');
  v_profile_digits text;
  v_attempt_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required.' using errcode = '42501';
  end if;
  if p_quote_id is null or p_user_id is null then
    raise exception 'A valid customer and quote are required.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select * into v_profile from public.profiles where id = p_user_id for update;
  if not found or upper(coalesce(v_profile.country_code, '')) = 'UG' then
    raise exception 'This payment route is not available for the customer country.'
      using errcode = '42501';
  end if;
  select * into v_attempt
    from public.activation_payment_attempts
   where quote_id = p_quote_id and user_id = p_user_id
   for update;
  if found then
    return jsonb_build_object(
      'success', true, 'duplicate', true, 'attempt_id', v_attempt.id,
      'reference', v_attempt.transaction_reference, 'status', v_attempt.status,
      'payment_method', v_attempt.payment_method
    );
  end if;

  select * into v_quote
    from public.activation_payment_quotes
   where id = p_quote_id and user_id = p_user_id
   for update;
  if not found or v_quote.used_at is not null or v_quote.expires_at <= now()
     or v_quote.country_group <> 'international'
     or v_quote.payment_method not in ('mobile_money', 'card')
     or v_quote.provider_route_id is null then
    raise exception 'The activation quote is invalid, expired, or already used.'
      using errcode = '22023';
  end if;
  if upper(v_quote.country_code) <> upper(coalesce(v_profile.country_code, '')) then
    raise exception 'The quote country does not match the customer profile.'
      using errcode = '42501';
  end if;
  if v_quote.payment_method <> 'card' and exists (
    select 1 from public.obpay_africa_country_settings a
     where a.country_code = upper(v_profile.country_code)
  ) then
    raise exception 'African Mobile Money payments must use the existing Africa checkout.'
      using errcode = '42501';
  end if;

  select * into v_country
    from public.activation_global_country_settings
   where country_code = v_quote.country_code
     and currency = v_quote.currency
     and is_default = true
     and enabled = true
     and merchant_approval_reference is not null
     and merchant_approved_at is not null
   for share;
  if not found then
    raise exception 'The country and currency are not approved for collection.';
  end if;

  select * into v_provider
    from public.activation_global_payment_providers
   where provider_code = (
     select r.provider_code
       from public.activation_global_payment_routes r
      where r.id = v_quote.provider_route_id
   )
     and enabled = true
     and adapter = 'obpay'
   for share;
  if not found then
    raise exception 'The configured payment provider is unavailable.';
  end if;

  select * into v_route
    from public.activation_global_payment_routes
   where id = v_quote.provider_route_id
     and country_code = v_quote.country_code
     and currency = v_quote.currency
     and provider_code = v_provider.provider_code
     and payment_method = v_quote.payment_method
     and enabled = true
     and merchant_approved = true
     and merchant_approval_reference is not null
     and merchant_approved_at is not null
     and live_tested = true
     and live_test_reference is not null
     and live_tested_at is not null
     and live_tested_by is not null
   for share;
  if not found or v_route.network_code is distinct from v_quote.network_code then
    raise exception 'The configured payment route is unavailable.';
  end if;
  if v_quote.payment_method = 'card'
     and (not v_route.hosted_checkout
       or coalesce(array_length(v_provider.checkout_hosts, 1), 0) = 0) then
    raise exception 'A verified hosted card-checkout domain is not configured.';
  end if;
  if coalesce(array_length(v_provider.webhook_event_names, 1), 0) = 0 then
    raise exception 'The provider webhook event contract is not configured.';
  end if;
  if v_quote.payment_method = 'mobile_money'
     and v_provider.mobile_network_parameter is null then
    raise exception 'The provider mobile-network request field is not configured.';
  end if;
  if v_quote.payment_method = 'mobile_money' then
    v_profile_digits := regexp_replace(coalesce(v_profile.phone, ''), '[^0-9]', '', 'g');
    if length(v_phone_digits) < 7 or length(v_phone_digits) > 15
       or v_phone_digits <> v_profile_digits then
      raise exception 'The payment number must match the phone number registered to this account.';
    end if;
  else
    v_phone_digits := '';
  end if;

  if not exists (
    select 1 from public.activation_global_activation_prices p
     where p.country_code = v_quote.country_code
       and p.currency = v_quote.currency
       and p.package_code = v_quote.package_code
       and p.fee_amount = v_quote.expected_amount
       and p.commission_l1_ugx = v_quote.commission_l1_ugx
       and p.commission_l2_ugx = v_quote.commission_l2_ugx
       and p.commission_l3_ugx = v_quote.commission_l3_ugx
  ) then
    raise exception 'The activation price changed. Request a new quote.';
  end if;

  if exists (
    select 1 from public.activation_payment_submissions a
     where a.user_id = p_user_id and a.status in ('pending', 'verified')
  ) or exists (
    select 1 from public.activation_payment_attempts a
     where a.user_id = p_user_id and a.status in ('initiating', 'pending', 'processing')
  ) then
    raise exception 'This account already has an activation payment in progress or an active activation.';
  end if;

  insert into public.activation_payment_attempts
    (user_id, quote_id, package_code, country_code, country_group, payment_method,
     payment_provider, provider, expected_amount, currency, accounting_amount_ugx,
     commission_l1_ugx, commission_l2_ugx, commission_l3_ugx,
     fx_rate, fx_provider, fx_as_of, payer_phone, transaction_reference, status,
     provider_route_id, network_code)
  values
    (p_user_id, v_quote.id, v_quote.package_code, v_quote.country_code, 'international',
     v_quote.payment_method, v_provider.provider_code, v_provider.display_name,
     v_quote.expected_amount, v_quote.currency, v_quote.accounting_amount_ugx,
     v_quote.commission_l1_ugx, v_quote.commission_l2_ugx, v_quote.commission_l3_ugx,
     v_quote.fx_rate, v_quote.fx_provider, v_quote.fx_as_of,
     nullif(v_phone_digits, ''), v_reference, 'initiating',
     v_route.id, v_route.network_code)
  returning id into v_attempt_id;

  update public.activation_payment_quotes set used_at = now() where id = v_quote.id;
  return jsonb_build_object(
    'success', true, 'duplicate', false, 'attempt_id', v_attempt_id,
    'reference', v_reference, 'status', 'initiating',
    'payment_method', v_quote.payment_method,
    'amount', v_quote.expected_amount, 'currency', v_quote.currency,
    'network_code', v_route.network_code,
    'provider_network_code', v_route.provider_network_code,
    'provider_code', v_provider.provider_code,
    'adapter', v_provider.adapter
  );
end;
$$;

revoke all on function public.create_configured_activation_attempt(uuid,uuid,text)
  from public, anon, authenticated;
grant execute on function public.create_configured_activation_attempt(uuid,uuid,text)
  to service_role;

create or replace function public.record_configured_activation_response(
  p_reference text,
  p_status text,
  p_provider_reference text default null,
  p_failure_reason text default null
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required.' using errcode = '42501';
  end if;
  select * into v_attempt
    from public.activation_payment_attempts
   where transaction_reference = btrim(p_reference)
   for update;
  if not found or v_attempt.country_group <> 'international'
     or v_attempt.provider_route_id is null then
    raise exception 'Configured activation attempt not found.' using errcode = '22023';
  end if;
  if p_status not in ('initiating', 'pending', 'processing', 'failed', 'expired', 'disputed') then
    raise exception 'Invalid configured activation status.' using errcode = '22023';
  end if;
  if v_attempt.status in ('completed', 'failed', 'expired', 'disputed') then
    return jsonb_build_object(
      'success', true, 'status', v_attempt.status, 'unchanged', true
    );
  end if;

  update public.activation_payment_attempts
     set status = p_status,
         provider_transaction_id = coalesce(
           nullif(btrim(coalesce(p_provider_reference, '')), ''),
           provider_transaction_id
         ),
         provider_reference = coalesce(
           nullif(btrim(coalesce(p_provider_reference, '')), ''),
           provider_reference
         ),
         failure_reason = left(nullif(btrim(coalesce(p_failure_reason, '')), ''), 500),
         completed_at = case when p_status in ('failed', 'expired') then now() else completed_at end,
         updated_at = now()
   where id = v_attempt.id;
  if p_status in ('failed', 'expired', 'disputed') then
    delete from public.activation_payment_attempt_secure_data
     where attempt_id = v_attempt.id;
  end if;
  return jsonb_build_object('success', true, 'status', p_status);
end;
$$;

revoke all on function public.record_configured_activation_response(text,text,text,text)
  from public, anon, authenticated;
grant execute on function public.record_configured_activation_response(text,text,text,text)
  to service_role;

create or replace function public.store_configured_activation_checkout_url(
  p_attempt_id uuid,
  p_checkout_url text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required.' using errcode = '42501';
  end if;
  if p_attempt_id is null or p_checkout_url is null
     or length(p_checkout_url) > 2048
     or p_checkout_url !~ '^https://' then
    raise exception 'A valid hosted checkout URL is required.' using errcode = '22023';
  end if;
  select * into v_attempt
    from public.activation_payment_attempts
   where id = p_attempt_id
   for update;
  if not found or v_attempt.country_group <> 'international'
     or v_attempt.payment_method <> 'card'
     or v_attempt.provider_route_id is null then
    raise exception 'Configured card attempt not found.' using errcode = '22023';
  end if;
  if v_attempt.status not in ('initiating', 'pending', 'processing') then
    return jsonb_build_object('success', true, 'stored', false, 'status', v_attempt.status);
  end if;

  insert into public.activation_payment_attempt_secure_data(attempt_id, checkout_url)
  values (v_attempt.id, p_checkout_url)
  on conflict (attempt_id) do update
     set checkout_url = excluded.checkout_url,
         created_at = now();
  return jsonb_build_object('success', true, 'stored', true, 'status', v_attempt.status);
end;
$$;

revoke all on function public.store_configured_activation_checkout_url(uuid,text)
  from public, anon, authenticated;
grant execute on function public.store_configured_activation_checkout_url(uuid,text)
  to service_role;

create or replace function public.process_configured_activation_status(
  p_reference text,
  p_status text,
  p_amount numeric,
  p_currency text,
  p_provider_transaction_id text,
  p_verification_source text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
  v_activation_id uuid;
  v_transaction_id text := nullif(btrim(coalesce(p_provider_transaction_id, '')), '');
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required.' using errcode = '42501';
  end if;
  select * into v_attempt
    from public.activation_payment_attempts
   where transaction_reference = btrim(p_reference)
   for update;
  if not found or v_attempt.country_group <> 'international'
     or v_attempt.provider_route_id is null then
    return jsonb_build_object('success', true, 'outcome', 'unmatched_reference');
  end if;
  if v_attempt.status = 'completed' then
    return jsonb_build_object(
      'success', true, 'outcome', 'duplicate_completed_transaction',
      'activation_submission_id', v_attempt.activation_submission_id
    );
  end if;
  if v_attempt.status in ('failed', 'expired', 'disputed') then
    return jsonb_build_object('success', true, 'outcome', 'terminal_attempt_unchanged');
  end if;
  if p_status not in ('successful', 'failed') then
    return jsonb_build_object('success', true, 'outcome', 'still_pending');
  end if;
  if p_amount is distinct from v_attempt.expected_amount
     or upper(btrim(coalesce(p_currency, ''))) <> upper(v_attempt.currency) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'Provider transaction amount or currency did not match the quote.',
           updated_at = now()
     where id = v_attempt.id;
    delete from public.activation_payment_attempt_secure_data
     where attempt_id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'amount_or_currency_mismatch');
  end if;
  if p_status = 'failed' then
    update public.activation_payment_attempts
       set status = 'failed', completed_at = now(), updated_at = now()
     where id = v_attempt.id;
    delete from public.activation_payment_attempt_secure_data
     where attempt_id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'collection_failed');
  end if;
  if v_transaction_id is null or length(v_transaction_id) > 200
     or p_verification_source is null
     or p_verification_source not in ('provider_status_lookup', 'signed_webhook') then
    raise exception 'Verified provider transaction details are incomplete.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_attempt.user_id::text, 0));
  if exists (
    select 1 from public.activation_payment_submissions a
     where a.user_id = v_attempt.user_id and a.status in ('pending', 'verified')
  ) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'A pending or active activation already exists for this member.',
           updated_at = now()
     where id = v_attempt.id;
    delete from public.activation_payment_attempt_secure_data
     where attempt_id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'member_already_has_activation');
  end if;

  insert into public.activation_payment_submissions
    (user_id, amount, currency, payment_method, payment_reference, status,
     package_code, country_code, country_group, accounting_amount_ugx,
     commission_l1_ugx, commission_l2_ugx, commission_l3_ugx,
     fx_rate, fx_provider, fx_as_of, payer_phone, quote_id,
     payment_provider, provider_transaction_id, verification_source)
  values
    (v_attempt.user_id, v_attempt.accounting_amount_ugx, 'UGX',
     v_attempt.payment_method, v_attempt.transaction_reference, 'pending',
     v_attempt.package_code, v_attempt.country_code, 'international',
     v_attempt.accounting_amount_ugx, v_attempt.commission_l1_ugx,
     v_attempt.commission_l2_ugx, v_attempt.commission_l3_ugx,
     v_attempt.fx_rate, v_attempt.fx_provider, v_attempt.fx_as_of,
     v_attempt.payer_phone, v_attempt.quote_id, v_attempt.payment_provider,
     v_transaction_id, p_verification_source)
  returning id into v_activation_id;

  update public.activation_payment_attempts
     set status = 'completed',
         provider_transaction_id = v_transaction_id,
         activation_submission_id = v_activation_id,
         completed_at = now(),
         updated_at = now()
   where id = v_attempt.id;
  delete from public.activation_payment_attempt_secure_data
   where attempt_id = v_attempt.id;
  update public.activation_payment_submissions
     set status = 'verified', reviewed_at = now(), activated_at = now()
   where id = v_activation_id;

  insert into public.email_outbox
    (user_id, recipient_email, subject, html_body, text_body, status,
     activation_submission_id, idempotency_key)
  select a.user_id, coalesce(p.contact_email, u.email),
    'Payruxa activation confirmed',
    '<p>Your ' || upper(a.package_code) || ' activation payment was confirmed by the payment provider. Your account is active.</p>',
    'Your ' || upper(a.package_code) || ' activation payment was confirmed by the payment provider. Your account is active.',
    'pending', a.id, 'activation_global_confirmation_email:' || a.id::text
    from public.activation_payment_submissions a
    join public.profiles p on p.id = a.user_id
    left join auth.users u on u.id = a.user_id
   where a.id = v_activation_id and coalesce(p.contact_email, u.email) is not null
  on conflict (idempotency_key) do nothing;

  return jsonb_build_object('success', true, 'outcome', 'activated',
    'activation_submission_id', v_activation_id);
end;
$$;

revoke all on function public.process_configured_activation_status(text,text,numeric,text,text,text)
  from public, anon, authenticated;
grant execute on function public.process_configured_activation_status(text,text,numeric,text,text,text)
  to service_role;

commit;
