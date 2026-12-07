-- Additive ObPay non-Uganda activation configuration.
-- Uganda is intentionally excluded from every table and function in this migration.
-- All country capabilities default to disabled; no live payment route is enabled here.

create table if not exists public.obpay_africa_country_settings (
  country_code text primary key check (country_code ~ '^[A-Z]{2}$' and country_code <> 'UG'),
  country_name text not null,
  currency text not null check (currency ~ '^[A-Z]{3}$'),
  pricing_region text not null default 'other_africa' check (pricing_region in ('east_africa','other_africa','international')),
  collection_enabled boolean not null default false,
  payout_enabled boolean not null default false,
  payment_method text not null default 'mobile_money'
    check (payment_method = 'mobile_money'),
  phone_country_prefix text not null,
  phone_national_length integer not null check (phone_national_length between 7 and 12),
  payout_minimum numeric(20,2),
  payout_network_fee_percent numeric(7,4),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  constraint obpay_africa_country_settings_no_uganda check (country_code <> 'UG')
);

create table if not exists public.obpay_africa_activation_prices (
  country_code text not null references public.obpay_africa_country_settings(country_code) on delete cascade,
  package_code text not null check (package_code = 'activation'),
  fee_amount numeric(20,2) check (fee_amount > 0), -- legacy display field; live quotes use regional base pricing and fresh FX
  commission_l1_ugx numeric(20,2) not null default 0 check (commission_l1_ugx >= 0),
  commission_l2_ugx numeric(20,2) not null default 0 check (commission_l2_ugx >= 0),
  commission_l3_ugx numeric(20,2) not null default 0 check (commission_l3_ugx >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (country_code, package_code)
);

alter table public.obpay_africa_country_settings enable row level security;
alter table public.obpay_africa_activation_prices enable row level security;

revoke all on public.obpay_africa_country_settings from anon, authenticated;
revoke all on public.obpay_africa_activation_prices from anon, authenticated;
grant select, insert, update, delete on public.obpay_africa_country_settings to service_role;
grant select, insert, update, delete on public.obpay_africa_activation_prices to service_role;

-- Country-specific phone canonicalization. Input is digits only; output is E.164 digits without '+'.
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
begin
  select * into v_cfg
    from public.obpay_africa_country_settings
   where country_code = upper(btrim(coalesce(p_country_code, '')));
  if not found or v_cfg.country_code = 'UG' then
    raise exception 'Unsupported non-Uganda country.' using errcode = '22023';
  end if;

  if left(v_digits, length(v_cfg.phone_country_prefix)) = v_cfg.phone_country_prefix
     and length(v_digits) = length(v_cfg.phone_country_prefix) + v_cfg.phone_national_length then
    return v_digits;
  end if;

  v_national := regexp_replace(v_digits, '^0', '');
  if length(v_national) = v_cfg.phone_national_length then
    return v_cfg.phone_country_prefix || v_national;
  end if;

  raise exception 'Enter a valid phone number for the selected country.' using errcode = '22023';
end;
$$;

revoke all on function public.obpay_africa_normalize_phone(text,text) from public, anon, authenticated;
grant execute on function public.obpay_africa_normalize_phone(text,text) to service_role;

-- Dedicated RPC: cannot create attempts for Uganda, even if called directly.
create or replace function public.create_obpay_africa_activation_attempt(
  p_quote_id uuid,
  p_user_id uuid,
  p_payer_phone text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quote public.activation_payment_quotes%rowtype;
  v_profile public.profiles%rowtype;
  v_config public.obpay_africa_country_settings%rowtype;
  v_profile_phone text;
  v_payer_phone text;
  v_reference text := 'AF-OBP-' || upper(replace(gen_random_uuid()::text, '-', ''));
  v_attempt_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;
  if p_user_id is null or p_quote_id is null then
    raise exception 'A valid customer and quote are required.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select * into v_profile from public.profiles where id = p_user_id for update;
  if not found then raise exception 'Customer profile not found.'; end if;
  if upper(coalesce(v_profile.country_code, '')) = 'UG' then
    raise exception 'Uganda must use its existing protected payment checkout.' using errcode = '42501';
  end if;

  select * into v_quote
    from public.activation_payment_quotes
   where id = p_quote_id and user_id = p_user_id
   for update;
  if not found or v_quote.used_at is not null or v_quote.expires_at <= now() then
    raise exception 'The activation quote is invalid, expired, or already used.';
  end if;
  if v_quote.country_code <> upper(coalesce(v_profile.country_code, '')) then
    raise exception 'The quote country does not match the customer profile.' using errcode = '42501';
  end if;

  select * into v_config from public.obpay_africa_country_settings
   where country_code = v_quote.country_code
     and currency = v_quote.currency
     and collection_enabled = true
   for share;
  if not found or v_config.country_code = 'UG' then
    raise exception 'ObPay collection is not enabled for this country and currency.';
  end if;

  if v_quote.payment_method <> 'mobile_money' then
    raise exception 'The quote is not for Mobile Money.';
  end if;

  select regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g')
    into v_profile_phone from public.profiles where id = p_user_id;
  v_profile_phone := public.obpay_africa_normalize_phone(v_quote.country_code, v_profile_phone);
  v_payer_phone := public.obpay_africa_normalize_phone(v_quote.country_code, p_payer_phone);
  if v_profile_phone <> v_payer_phone then
    raise exception 'The payment number must match the phone number registered to this account.';
  end if;

  if not exists (
    select 1 from public.obpay_africa_activation_prices p
     where p.country_code = v_quote.country_code
       and p.package_code = v_quote.package_code
       and p.commission_l1_ugx = v_quote.commission_l1_ugx
       and p.commission_l2_ugx = v_quote.commission_l2_ugx
       and p.commission_l3_ugx = v_quote.commission_l3_ugx
  ) then
    raise exception 'The activation price or commission configuration has changed. Request a new quote.';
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
     fx_rate, fx_provider, fx_as_of, payer_phone, transaction_reference, status)
  values
    (p_user_id, v_quote.id, v_quote.package_code, v_quote.country_code, 'africa',
     'mobile_money', 'OBPay', 'OBPay', v_quote.expected_amount, v_quote.currency,
     v_quote.accounting_amount_ugx, v_quote.commission_l1_ugx, v_quote.commission_l2_ugx,
     v_quote.commission_l3_ugx, v_quote.fx_rate, v_quote.fx_provider, v_quote.fx_as_of,
     v_payer_phone, v_reference, 'initiating')
  returning id into v_attempt_id;

  update public.activation_payment_quotes set used_at = now() where id = v_quote.id;
  return jsonb_build_object(
    'success', true, 'attempt_id', v_attempt_id, 'reference', v_reference,
    'amount', v_quote.expected_amount, 'currency', v_quote.currency,
    'package_code', v_quote.package_code
  );
end;
$$;

revoke all on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) to service_role;

alter table public.obpay_africa_country_settings
  add column if not exists merchant_live_confirmed boolean not null default false,
  add column if not exists merchant_live_confirmed_at timestamptz;

-- Candidate country metadata only. No candidate is enabled by this migration.
insert into public.obpay_africa_country_settings
  (country_code, country_name, currency, pricing_region, phone_country_prefix, phone_national_length)
values
  ('TZ','Tanzania','TZS','east_africa','255',9),
  ('KE','Kenya','KES','east_africa','254',9),
  ('RW','Rwanda','RWF','east_africa','250',9),
  ('BI','Burundi','BIF','east_africa','257',8),
  ('NG','Nigeria','NGN','other_africa','234',10),
  ('GH','Ghana','GHS','other_africa','233',9),
  ('SN','Senegal','XOF','other_africa','221',9),
  ('CI','Côte d’Ivoire','XOF','other_africa','225',10),
  ('ZM','Zambia','ZMW','other_africa','260',9),
  ('SL','Sierra Leone','SLE','other_africa','232',8),
  ('CD','DR Congo','CDF','other_africa','243',9),
  ('CM','Cameroon','XAF','other_africa','237',9)
on conflict (country_code) do nothing;


-- Extend only the shared quote/attempt records to carry local currencies.
-- Activation submissions remain UGX-denominated internal accounting records.
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_currency_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_country_group_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','international','africa']));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_currency_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_country_group_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','africa']));

-- Foreign-currency ObPay collections are finalized through this isolated RPC.
-- The verified activation submission stores the UGX accounting value; the attempt
-- retains the exact local currency amount used to reconcile ObPay's transaction.
create or replace function public.process_obpay_africa_activation_status(
  p_reference text,
  p_status text,
  p_amount numeric,
  p_currency text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
  v_activation_id uuid;
  v_event text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;

  select * into v_attempt
    from public.activation_payment_attempts
   where transaction_reference = btrim(p_reference)
   for update;

  if not found then
    return jsonb_build_object('success', true, 'outcome', 'unmatched_reference');
  end if;
  if v_attempt.country_code = 'UG' or v_attempt.country_group <> 'africa'
     or v_attempt.provider not in ('OBPay','OBPAY') then
    return jsonb_build_object('success', true, 'outcome', 'wrong_payment_route');
  end if;

  if p_status = 'success' then v_event := 'collection.success';
  elsif p_status = 'failed' then v_event := 'collection.failed';
  else return jsonb_build_object('success', true, 'outcome', 'still_pending');
  end if;

  if p_amount is distinct from v_attempt.expected_amount
     or upper(btrim(coalesce(p_currency,''))) <> upper(v_attempt.currency) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'ObPay status amount or currency did not match the quoted local-currency amount.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'amount_or_currency_mismatch');
  end if;

  if v_attempt.status = 'completed' then
    return jsonb_build_object('success', true, 'outcome', 'duplicate_completed_transaction',
      'activation_submission_id', v_attempt.activation_submission_id);
  end if;

  if v_attempt.status in ('failed','expired','disputed') then
    return jsonb_build_object('success', true, 'outcome', 'terminal_attempt_unchanged',
      'status', v_attempt.status);
  end if;

  if v_event = 'collection.failed' then
    update public.activation_payment_attempts
       set status = 'failed', completed_at = now(), updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'collection_failed');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_attempt.user_id::text, 0));
  if exists (
    select 1 from public.activation_payment_submissions a
     where a.user_id = v_attempt.user_id and a.status in ('pending','verified')
  ) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'A pending or active activation already exists for this member.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'member_already_has_activation');
  end if;

  insert into public.activation_payment_submissions
    (user_id, amount, currency, payment_method, payment_reference, status,
     package_code, country_code, country_group, accounting_amount_ugx,
     commission_l1_ugx, commission_l2_ugx, commission_l3_ugx,
     fx_rate, fx_provider, fx_as_of, payer_phone, quote_id,
     payment_provider, provider_transaction_id, verification_source)
  values
    (v_attempt.user_id, v_attempt.accounting_amount_ugx, 'UGX', 'mobile_money',
     v_attempt.transaction_reference, 'pending', v_attempt.package_code,
     v_attempt.country_code, 'africa', v_attempt.accounting_amount_ugx,
     v_attempt.commission_l1_ugx, v_attempt.commission_l2_ugx, v_attempt.commission_l3_ugx,
     v_attempt.fx_rate, v_attempt.fx_provider, v_attempt.fx_as_of, v_attempt.payer_phone,
     v_attempt.quote_id, 'OBPay', v_attempt.transaction_reference, 'obpay_africa_status_lookup')
  returning id into v_activation_id;

  update public.activation_payment_attempts
     set status = 'completed',
         provider_transaction_id = coalesce(provider_transaction_id, transaction_reference),
         activation_submission_id = v_activation_id,
         completed_at = now(),
         updated_at = now()
   where id = v_attempt.id;

  update public.activation_payment_submissions
     set status = 'verified', reviewed_at = now(), activated_at = now()
   where id = v_activation_id;

  insert into public.email_outbox
    (user_id, recipient_email, subject, html_body, text_body, status,
     activation_submission_id, idempotency_key)
  select a.user_id, coalesce(p.contact_email, u.email),
    'Payruxa activation confirmed',
    '<p>Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.</p>',
    'Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.',
    'pending', a.id, 'activation_obpay_africa_confirmation_email:' || a.id::text
    from public.activation_payment_submissions a
    join public.profiles p on p.id = a.user_id
    left join auth.users u on u.id = a.user_id
   where a.id = v_activation_id and coalesce(p.contact_email, u.email) is not null
  on conflict (idempotency_key) do nothing;

  return jsonb_build_object('success', true, 'outcome', 'activated',
    'activation_submission_id', v_activation_id);
end;
$$;

revoke all on function public.process_obpay_africa_activation_status(text,text,numeric,text) from public, anon, authenticated;
grant execute on function public.process_obpay_africa_activation_status(text,text,numeric,text) to service_role;
),
  pricing_region text not null default 'other_africa' check (pricing_region in ('east_africa','other_africa','international')),
  collection_enabled boolean not null default false,
  payout_enabled boolean not null default false,
  payment_method text not null default 'mobile_money'
    check (payment_method = 'mobile_money'),
  phone_country_prefix text not null,
  phone_national_length integer not null check (phone_national_length between 7 and 12),
  payout_minimum numeric(20,2),
  payout_network_fee_percent numeric(7,4),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  constraint obpay_africa_country_settings_no_uganda check (country_code <> 'UG')
);

create table if not exists public.obpay_africa_activation_prices (
  country_code text not null references public.obpay_africa_country_settings(country_code) on delete cascade,
  package_code text not null check (package_code = 'activation'),
  fee_amount numeric(20,2) not null check (fee_amount > 0),
  commission_l1_ugx numeric(20,2) not null default 0 check (commission_l1_ugx >= 0),
  commission_l2_ugx numeric(20,2) not null default 0 check (commission_l2_ugx >= 0),
  commission_l3_ugx numeric(20,2) not null default 0 check (commission_l3_ugx >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (country_code, package_code)
);

alter table public.obpay_africa_country_settings enable row level security;
alter table public.obpay_africa_activation_prices enable row level security;

revoke all on public.obpay_africa_country_settings from anon, authenticated;
revoke all on public.obpay_africa_activation_prices from anon, authenticated;
grant select, insert, update, delete on public.obpay_africa_country_settings to service_role;
grant select, insert, update, delete on public.obpay_africa_activation_prices to service_role;

-- Country-specific phone canonicalization. Input is digits only; output is E.164 digits without '+'.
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
begin
  select * into v_cfg
    from public.obpay_africa_country_settings
   where country_code = upper(btrim(coalesce(p_country_code, '')));
  if not found or v_cfg.country_code = 'UG' then
    raise exception 'Unsupported non-Uganda country.' using errcode = '22023';
  end if;

  if left(v_digits, length(v_cfg.phone_country_prefix)) = v_cfg.phone_country_prefix
     and length(v_digits) = length(v_cfg.phone_country_prefix) + v_cfg.phone_national_length then
    return v_digits;
  end if;

  v_national := regexp_replace(v_digits, '^0', '');
  if length(v_national) = v_cfg.phone_national_length then
    return v_cfg.phone_country_prefix || v_national;
  end if;

  raise exception 'Enter a valid phone number for the selected country.' using errcode = '22023';
end;
$$;

revoke all on function public.obpay_africa_normalize_phone(text,text) from public, anon, authenticated;
grant execute on function public.obpay_africa_normalize_phone(text,text) to service_role;

-- Dedicated RPC: cannot create attempts for Uganda, even if called directly.
create or replace function public.create_obpay_africa_activation_attempt(
  p_quote_id uuid,
  p_user_id uuid,
  p_payer_phone text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quote public.activation_payment_quotes%rowtype;
  v_profile public.profiles%rowtype;
  v_config public.obpay_africa_country_settings%rowtype;
  v_profile_phone text;
  v_payer_phone text;
  v_reference text := 'AF-OBP-' || upper(replace(gen_random_uuid()::text, '-', ''));
  v_attempt_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;
  if p_user_id is null or p_quote_id is null then
    raise exception 'A valid customer and quote are required.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select * into v_profile from public.profiles where id = p_user_id for update;
  if not found then raise exception 'Customer profile not found.'; end if;
  if upper(coalesce(v_profile.country_code, '')) = 'UG' then
    raise exception 'Uganda must use its existing protected payment checkout.' using errcode = '42501';
  end if;

  select * into v_quote
    from public.activation_payment_quotes
   where id = p_quote_id and user_id = p_user_id
   for update;
  if not found or v_quote.used_at is not null or v_quote.expires_at <= now() then
    raise exception 'The activation quote is invalid, expired, or already used.';
  end if;
  if v_quote.country_code <> upper(coalesce(v_profile.country_code, '')) then
    raise exception 'The quote country does not match the customer profile.' using errcode = '42501';
  end if;

  select * into v_config from public.obpay_africa_country_settings
   where country_code = v_quote.country_code
     and currency = v_quote.currency
     and collection_enabled = true
   for share;
  if not found or v_config.country_code = 'UG' then
    raise exception 'ObPay collection is not enabled for this country and currency.';
  end if;

  if v_quote.payment_method <> 'mobile_money' then
    raise exception 'The quote is not for Mobile Money.';
  end if;

  select regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g')
    into v_profile_phone from public.profiles where id = p_user_id;
  v_profile_phone := public.obpay_africa_normalize_phone(v_quote.country_code, v_profile_phone);
  v_payer_phone := public.obpay_africa_normalize_phone(v_quote.country_code, p_payer_phone);
  if v_profile_phone <> v_payer_phone then
    raise exception 'The payment number must match the phone number registered to this account.';
  end if;

  if not exists (
    select 1 from public.obpay_africa_activation_prices p
     where p.country_code = v_quote.country_code
       and p.package_code = v_quote.package_code
       and p.fee_amount = v_quote.expected_amount
       and p.commission_l1_ugx = v_quote.commission_l1_ugx
       and p.commission_l2_ugx = v_quote.commission_l2_ugx
       and p.commission_l3_ugx = v_quote.commission_l3_ugx
  ) then
    raise exception 'The activation price or commission configuration has changed. Request a new quote.';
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
     fx_rate, fx_provider, fx_as_of, payer_phone, transaction_reference, status)
  values
    (p_user_id, v_quote.id, v_quote.package_code, v_quote.country_code, 'africa',
     'mobile_money', 'OBPay', 'OBPay', v_quote.expected_amount, v_quote.currency,
     v_quote.accounting_amount_ugx, v_quote.commission_l1_ugx, v_quote.commission_l2_ugx,
     v_quote.commission_l3_ugx, v_quote.fx_rate, v_quote.fx_provider, v_quote.fx_as_of,
     v_payer_phone, v_reference, 'initiating')
  returning id into v_attempt_id;

  update public.activation_payment_quotes set used_at = now() where id = v_quote.id;
  return jsonb_build_object(
    'success', true, 'attempt_id', v_attempt_id, 'reference', v_reference,
    'amount', v_quote.expected_amount, 'currency', v_quote.currency,
    'package_code', v_quote.package_code
  );
end;
$$;

revoke all on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) to service_role;

alter table public.obpay_africa_country_settings
  add column if not exists merchant_live_confirmed boolean not null default false,
  add column if not exists merchant_live_confirmed_at timestamptz;

-- Candidate country metadata only. No candidate is enabled by this migration.
insert into public.obpay_africa_country_settings
  (country_code, country_name, currency, phone_country_prefix, phone_national_length)
values
  ('TZ','Tanzania','TZS','255',9),
  ('KE','Kenya','KES','254',9),
  ('RW','Rwanda','RWF','250',9),
  ('BI','Burundi','BIF','257',8),
  ('NG','Nigeria','NGN','234',10),
  ('GH','Ghana','GHS','233',9),
  ('SN','Senegal','XOF','221',9),
  ('CI','Côte d’Ivoire','XOF','225',10),
  ('ZM','Zambia','ZMW','260',9),
  ('SL','Sierra Leone','SLE','232',8),
  ('CD','DR Congo','CDF','243',9),
  ('CM','Cameroon','XAF','237',9)
on conflict (country_code) do nothing;


-- Extend only the shared quote/attempt records to carry local currencies.
-- Activation submissions remain UGX-denominated internal accounting records.
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_currency_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_country_group_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','international','africa']));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_currency_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_country_group_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','africa']));

-- Foreign-currency ObPay collections are finalized through this isolated RPC.
-- The verified activation submission stores the UGX accounting value; the attempt
-- retains the exact local currency amount used to reconcile ObPay's transaction.
create or replace function public.process_obpay_africa_activation_status(
  p_reference text,
  p_status text,
  p_amount numeric,
  p_currency text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
  v_activation_id uuid;
  v_event text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;

  select * into v_attempt
    from public.activation_payment_attempts
   where transaction_reference = btrim(p_reference)
   for update;

  if not found then
    return jsonb_build_object('success', true, 'outcome', 'unmatched_reference');
  end if;
  if v_attempt.country_code = 'UG' or v_attempt.country_group <> 'africa'
     or v_attempt.provider not in ('OBPay','OBPAY') then
    return jsonb_build_object('success', true, 'outcome', 'wrong_payment_route');
  end if;

  if p_status = 'success' then v_event := 'collection.success';
  elsif p_status = 'failed' then v_event := 'collection.failed';
  else return jsonb_build_object('success', true, 'outcome', 'still_pending');
  end if;

  if p_amount is distinct from v_attempt.expected_amount
     or upper(btrim(coalesce(p_currency,''))) <> upper(v_attempt.currency) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'ObPay status amount or currency did not match the quoted local-currency amount.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'amount_or_currency_mismatch');
  end if;

  if v_attempt.status = 'completed' then
    return jsonb_build_object('success', true, 'outcome', 'duplicate_completed_transaction',
      'activation_submission_id', v_attempt.activation_submission_id);
  end if;

  if v_attempt.status in ('failed','expired','disputed') then
    return jsonb_build_object('success', true, 'outcome', 'terminal_attempt_unchanged',
      'status', v_attempt.status);
  end if;

  if v_event = 'collection.failed' then
    update public.activation_payment_attempts
       set status = 'failed', completed_at = now(), updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'collection_failed');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_attempt.user_id::text, 0));
  if exists (
    select 1 from public.activation_payment_submissions a
     where a.user_id = v_attempt.user_id and a.status in ('pending','verified')
  ) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'A pending or active activation already exists for this member.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'member_already_has_activation');
  end if;

  insert into public.activation_payment_submissions
    (user_id, amount, currency, payment_method, payment_reference, status,
     package_code, country_code, country_group, accounting_amount_ugx,
     commission_l1_ugx, commission_l2_ugx, commission_l3_ugx,
     fx_rate, fx_provider, fx_as_of, payer_phone, quote_id,
     payment_provider, provider_transaction_id, verification_source)
  values
    (v_attempt.user_id, v_attempt.accounting_amount_ugx, 'UGX', 'mobile_money',
     v_attempt.transaction_reference, 'pending', v_attempt.package_code,
     v_attempt.country_code, 'africa', v_attempt.accounting_amount_ugx,
     v_attempt.commission_l1_ugx, v_attempt.commission_l2_ugx, v_attempt.commission_l3_ugx,
     v_attempt.fx_rate, v_attempt.fx_provider, v_attempt.fx_as_of, v_attempt.payer_phone,
     v_attempt.quote_id, 'OBPay', v_attempt.transaction_reference, 'obpay_africa_status_lookup')
  returning id into v_activation_id;

  update public.activation_payment_attempts
     set status = 'completed',
         provider_transaction_id = coalesce(provider_transaction_id, transaction_reference),
         activation_submission_id = v_activation_id,
         completed_at = now(),
         updated_at = now()
   where id = v_attempt.id;

  update public.activation_payment_submissions
     set status = 'verified', reviewed_at = now(), activated_at = now()
   where id = v_activation_id;

  insert into public.email_outbox
    (user_id, recipient_email, subject, html_body, text_body, status,
     activation_submission_id, idempotency_key)
  select a.user_id, coalesce(p.contact_email, u.email),
    'Payruxa activation confirmed',
    '<p>Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.</p>',
    'Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.',
    'pending', a.id, 'activation_obpay_africa_confirmation_email:' || a.id::text
    from public.activation_payment_submissions a
    join public.profiles p on p.id = a.user_id
    left join auth.users u on u.id = a.user_id
   where a.id = v_activation_id and coalesce(p.contact_email, u.email) is not null
  on conflict (idempotency_key) do nothing;

  return jsonb_build_object('success', true, 'outcome', 'activated',
    'activation_submission_id', v_activation_id);
end;
$$;

revoke all on function public.process_obpay_africa_activation_status(text,text,numeric,text) from public, anon, authenticated;
grant execute on function public.process_obpay_africa_activation_status(text,text,numeric,text) to service_role;
),
  pricing_region text not null default 'other_africa' check (pricing_region in ('east_africa','other_africa','international')),
  collection_enabled boolean not null default false,
  payout_enabled boolean not null default false,
  payment_method text not null default 'mobile_money'
    check (payment_method = 'mobile_money'),
  phone_country_prefix text not null,
  phone_national_length integer not null check (phone_national_length between 7 and 12),
  payout_minimum numeric(20,2),
  payout_network_fee_percent numeric(7,4),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  constraint obpay_africa_country_settings_no_uganda check (country_code <> 'UG')
);

create table if not exists public.obpay_africa_activation_prices (
  country_code text not null references public.obpay_africa_country_settings(country_code) on delete cascade,
  package_code text not null check (package_code = 'activation'),
  fee_amount numeric(20,2) check (fee_amount > 0), -- legacy display field; live quotes use regional base pricing and fresh FX
  commission_l1_ugx numeric(20,2) not null default 0 check (commission_l1_ugx >= 0),
  commission_l2_ugx numeric(20,2) not null default 0 check (commission_l2_ugx >= 0),
  commission_l3_ugx numeric(20,2) not null default 0 check (commission_l3_ugx >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (country_code, package_code)
);

alter table public.obpay_africa_country_settings enable row level security;
alter table public.obpay_africa_activation_prices enable row level security;

revoke all on public.obpay_africa_country_settings from anon, authenticated;
revoke all on public.obpay_africa_activation_prices from anon, authenticated;
grant select, insert, update, delete on public.obpay_africa_country_settings to service_role;
grant select, insert, update, delete on public.obpay_africa_activation_prices to service_role;

-- Country-specific phone canonicalization. Input is digits only; output is E.164 digits without '+'.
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
begin
  select * into v_cfg
    from public.obpay_africa_country_settings
   where country_code = upper(btrim(coalesce(p_country_code, '')));
  if not found or v_cfg.country_code = 'UG' then
    raise exception 'Unsupported non-Uganda country.' using errcode = '22023';
  end if;

  if left(v_digits, length(v_cfg.phone_country_prefix)) = v_cfg.phone_country_prefix
     and length(v_digits) = length(v_cfg.phone_country_prefix) + v_cfg.phone_national_length then
    return v_digits;
  end if;

  v_national := regexp_replace(v_digits, '^0', '');
  if length(v_national) = v_cfg.phone_national_length then
    return v_cfg.phone_country_prefix || v_national;
  end if;

  raise exception 'Enter a valid phone number for the selected country.' using errcode = '22023';
end;
$$;

revoke all on function public.obpay_africa_normalize_phone(text,text) from public, anon, authenticated;
grant execute on function public.obpay_africa_normalize_phone(text,text) to service_role;

-- Dedicated RPC: cannot create attempts for Uganda, even if called directly.
create or replace function public.create_obpay_africa_activation_attempt(
  p_quote_id uuid,
  p_user_id uuid,
  p_payer_phone text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quote public.activation_payment_quotes%rowtype;
  v_profile public.profiles%rowtype;
  v_config public.obpay_africa_country_settings%rowtype;
  v_profile_phone text;
  v_payer_phone text;
  v_reference text := 'AF-OBP-' || upper(replace(gen_random_uuid()::text, '-', ''));
  v_attempt_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;
  if p_user_id is null or p_quote_id is null then
    raise exception 'A valid customer and quote are required.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select * into v_profile from public.profiles where id = p_user_id for update;
  if not found then raise exception 'Customer profile not found.'; end if;
  if upper(coalesce(v_profile.country_code, '')) = 'UG' then
    raise exception 'Uganda must use its existing protected payment checkout.' using errcode = '42501';
  end if;

  select * into v_quote
    from public.activation_payment_quotes
   where id = p_quote_id and user_id = p_user_id
   for update;
  if not found or v_quote.used_at is not null or v_quote.expires_at <= now() then
    raise exception 'The activation quote is invalid, expired, or already used.';
  end if;
  if v_quote.country_code <> upper(coalesce(v_profile.country_code, '')) then
    raise exception 'The quote country does not match the customer profile.' using errcode = '42501';
  end if;

  select * into v_config from public.obpay_africa_country_settings
   where country_code = v_quote.country_code
     and currency = v_quote.currency
     and collection_enabled = true
   for share;
  if not found or v_config.country_code = 'UG' then
    raise exception 'ObPay collection is not enabled for this country and currency.';
  end if;

  if v_quote.payment_method <> 'mobile_money' then
    raise exception 'The quote is not for Mobile Money.';
  end if;

  select regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g')
    into v_profile_phone from public.profiles where id = p_user_id;
  v_profile_phone := public.obpay_africa_normalize_phone(v_quote.country_code, v_profile_phone);
  v_payer_phone := public.obpay_africa_normalize_phone(v_quote.country_code, p_payer_phone);
  if v_profile_phone <> v_payer_phone then
    raise exception 'The payment number must match the phone number registered to this account.';
  end if;

  if not exists (
    select 1 from public.obpay_africa_activation_prices p
     where p.country_code = v_quote.country_code
       and p.package_code = v_quote.package_code
       and p.commission_l1_ugx = v_quote.commission_l1_ugx
       and p.commission_l2_ugx = v_quote.commission_l2_ugx
       and p.commission_l3_ugx = v_quote.commission_l3_ugx
  ) then
    raise exception 'The activation price or commission configuration has changed. Request a new quote.';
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
     fx_rate, fx_provider, fx_as_of, payer_phone, transaction_reference, status)
  values
    (p_user_id, v_quote.id, v_quote.package_code, v_quote.country_code, 'africa',
     'mobile_money', 'OBPay', 'OBPay', v_quote.expected_amount, v_quote.currency,
     v_quote.accounting_amount_ugx, v_quote.commission_l1_ugx, v_quote.commission_l2_ugx,
     v_quote.commission_l3_ugx, v_quote.fx_rate, v_quote.fx_provider, v_quote.fx_as_of,
     v_payer_phone, v_reference, 'initiating')
  returning id into v_attempt_id;

  update public.activation_payment_quotes set used_at = now() where id = v_quote.id;
  return jsonb_build_object(
    'success', true, 'attempt_id', v_attempt_id, 'reference', v_reference,
    'amount', v_quote.expected_amount, 'currency', v_quote.currency,
    'package_code', v_quote.package_code
  );
end;
$$;

revoke all on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) to service_role;

alter table public.obpay_africa_country_settings
  add column if not exists merchant_live_confirmed boolean not null default false,
  add column if not exists merchant_live_confirmed_at timestamptz;

-- Candidate country metadata only. No candidate is enabled by this migration.
insert into public.obpay_africa_country_settings
  (country_code, country_name, currency, pricing_region, phone_country_prefix, phone_national_length)
values
  ('TZ','Tanzania','TZS','east_africa','255',9),
  ('KE','Kenya','KES','east_africa','254',9),
  ('RW','Rwanda','RWF','east_africa','250',9),
  ('BI','Burundi','BIF','east_africa','257',8),
  ('NG','Nigeria','NGN','other_africa','234',10),
  ('GH','Ghana','GHS','other_africa','233',9),
  ('SN','Senegal','XOF','other_africa','221',9),
  ('CI','Côte d’Ivoire','XOF','other_africa','225',10),
  ('ZM','Zambia','ZMW','other_africa','260',9),
  ('SL','Sierra Leone','SLE','other_africa','232',8),
  ('CD','DR Congo','CDF','other_africa','243',9),
  ('CM','Cameroon','XAF','other_africa','237',9)
on conflict (country_code) do nothing;


-- Extend only the shared quote/attempt records to carry local currencies.
-- Activation submissions remain UGX-denominated internal accounting records.
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_currency_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_country_group_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','international','africa']));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_currency_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_country_group_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','africa']));

-- Foreign-currency ObPay collections are finalized through this isolated RPC.
-- The verified activation submission stores the UGX accounting value; the attempt
-- retains the exact local currency amount used to reconcile ObPay's transaction.
create or replace function public.process_obpay_africa_activation_status(
  p_reference text,
  p_status text,
  p_amount numeric,
  p_currency text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
  v_activation_id uuid;
  v_event text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;

  select * into v_attempt
    from public.activation_payment_attempts
   where transaction_reference = btrim(p_reference)
   for update;

  if not found then
    return jsonb_build_object('success', true, 'outcome', 'unmatched_reference');
  end if;
  if v_attempt.country_code = 'UG' or v_attempt.country_group <> 'africa'
     or v_attempt.provider not in ('OBPay','OBPAY') then
    return jsonb_build_object('success', true, 'outcome', 'wrong_payment_route');
  end if;

  if p_status = 'success' then v_event := 'collection.success';
  elsif p_status = 'failed' then v_event := 'collection.failed';
  else return jsonb_build_object('success', true, 'outcome', 'still_pending');
  end if;

  if p_amount is distinct from v_attempt.expected_amount
     or upper(btrim(coalesce(p_currency,''))) <> upper(v_attempt.currency) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'ObPay status amount or currency did not match the quoted local-currency amount.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'amount_or_currency_mismatch');
  end if;

  if v_attempt.status = 'completed' then
    return jsonb_build_object('success', true, 'outcome', 'duplicate_completed_transaction',
      'activation_submission_id', v_attempt.activation_submission_id);
  end if;

  if v_attempt.status in ('failed','expired','disputed') then
    return jsonb_build_object('success', true, 'outcome', 'terminal_attempt_unchanged',
      'status', v_attempt.status);
  end if;

  if v_event = 'collection.failed' then
    update public.activation_payment_attempts
       set status = 'failed', completed_at = now(), updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'collection_failed');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_attempt.user_id::text, 0));
  if exists (
    select 1 from public.activation_payment_submissions a
     where a.user_id = v_attempt.user_id and a.status in ('pending','verified')
  ) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'A pending or active activation already exists for this member.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'member_already_has_activation');
  end if;

  insert into public.activation_payment_submissions
    (user_id, amount, currency, payment_method, payment_reference, status,
     package_code, country_code, country_group, accounting_amount_ugx,
     commission_l1_ugx, commission_l2_ugx, commission_l3_ugx,
     fx_rate, fx_provider, fx_as_of, payer_phone, quote_id,
     payment_provider, provider_transaction_id, verification_source)
  values
    (v_attempt.user_id, v_attempt.accounting_amount_ugx, 'UGX', 'mobile_money',
     v_attempt.transaction_reference, 'pending', v_attempt.package_code,
     v_attempt.country_code, 'africa', v_attempt.accounting_amount_ugx,
     v_attempt.commission_l1_ugx, v_attempt.commission_l2_ugx, v_attempt.commission_l3_ugx,
     v_attempt.fx_rate, v_attempt.fx_provider, v_attempt.fx_as_of, v_attempt.payer_phone,
     v_attempt.quote_id, 'OBPay', v_attempt.transaction_reference, 'obpay_africa_status_lookup')
  returning id into v_activation_id;

  update public.activation_payment_attempts
     set status = 'completed',
         provider_transaction_id = coalesce(provider_transaction_id, transaction_reference),
         activation_submission_id = v_activation_id,
         completed_at = now(),
         updated_at = now()
   where id = v_attempt.id;

  update public.activation_payment_submissions
     set status = 'verified', reviewed_at = now(), activated_at = now()
   where id = v_activation_id;

  insert into public.email_outbox
    (user_id, recipient_email, subject, html_body, text_body, status,
     activation_submission_id, idempotency_key)
  select a.user_id, coalesce(p.contact_email, u.email),
    'Payruxa activation confirmed',
    '<p>Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.</p>',
    'Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.',
    'pending', a.id, 'activation_obpay_africa_confirmation_email:' || a.id::text
    from public.activation_payment_submissions a
    join public.profiles p on p.id = a.user_id
    left join auth.users u on u.id = a.user_id
   where a.id = v_activation_id and coalesce(p.contact_email, u.email) is not null
  on conflict (idempotency_key) do nothing;

  return jsonb_build_object('success', true, 'outcome', 'activated',
    'activation_submission_id', v_activation_id);
end;
$$;

revoke all on function public.process_obpay_africa_activation_status(text,text,numeric,text) from public, anon, authenticated;
grant execute on function public.process_obpay_africa_activation_status(text,text,numeric,text) to service_role;
),
  pricing_region text not null default 'other_africa' check (pricing_region in ('east_africa','other_africa','international')),
  collection_enabled boolean not null default false,
  payout_enabled boolean not null default false,
  payment_method text not null default 'mobile_money'
    check (payment_method = 'mobile_money'),
  phone_country_prefix text not null,
  phone_national_length integer not null check (phone_national_length between 7 and 12),
  payout_minimum numeric(20,2),
  payout_network_fee_percent numeric(7,4),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  constraint obpay_africa_country_settings_no_uganda check (country_code <> 'UG')
);

create table if not exists public.obpay_africa_activation_prices (
  country_code text not null references public.obpay_africa_country_settings(country_code) on delete cascade,
  package_code text not null check (package_code = 'activation'),
  fee_amount numeric(20,2) not null check (fee_amount > 0),
  commission_l1_ugx numeric(20,2) not null default 0 check (commission_l1_ugx >= 0),
  commission_l2_ugx numeric(20,2) not null default 0 check (commission_l2_ugx >= 0),
  commission_l3_ugx numeric(20,2) not null default 0 check (commission_l3_ugx >= 0),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (country_code, package_code)
);

alter table public.obpay_africa_country_settings enable row level security;
alter table public.obpay_africa_activation_prices enable row level security;

revoke all on public.obpay_africa_country_settings from anon, authenticated;
revoke all on public.obpay_africa_activation_prices from anon, authenticated;
grant select, insert, update, delete on public.obpay_africa_country_settings to service_role;
grant select, insert, update, delete on public.obpay_africa_activation_prices to service_role;

-- Country-specific phone canonicalization. Input is digits only; output is E.164 digits without '+'.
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
begin
  select * into v_cfg
    from public.obpay_africa_country_settings
   where country_code = upper(btrim(coalesce(p_country_code, '')));
  if not found or v_cfg.country_code = 'UG' then
    raise exception 'Unsupported non-Uganda country.' using errcode = '22023';
  end if;

  if left(v_digits, length(v_cfg.phone_country_prefix)) = v_cfg.phone_country_prefix
     and length(v_digits) = length(v_cfg.phone_country_prefix) + v_cfg.phone_national_length then
    return v_digits;
  end if;

  v_national := regexp_replace(v_digits, '^0', '');
  if length(v_national) = v_cfg.phone_national_length then
    return v_cfg.phone_country_prefix || v_national;
  end if;

  raise exception 'Enter a valid phone number for the selected country.' using errcode = '22023';
end;
$$;

revoke all on function public.obpay_africa_normalize_phone(text,text) from public, anon, authenticated;
grant execute on function public.obpay_africa_normalize_phone(text,text) to service_role;

-- Dedicated RPC: cannot create attempts for Uganda, even if called directly.
create or replace function public.create_obpay_africa_activation_attempt(
  p_quote_id uuid,
  p_user_id uuid,
  p_payer_phone text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_quote public.activation_payment_quotes%rowtype;
  v_profile public.profiles%rowtype;
  v_config public.obpay_africa_country_settings%rowtype;
  v_profile_phone text;
  v_payer_phone text;
  v_reference text := 'AF-OBP-' || upper(replace(gen_random_uuid()::text, '-', ''));
  v_attempt_id uuid;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;
  if p_user_id is null or p_quote_id is null then
    raise exception 'A valid customer and quote are required.' using errcode = '22023';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 0));

  select * into v_profile from public.profiles where id = p_user_id for update;
  if not found then raise exception 'Customer profile not found.'; end if;
  if upper(coalesce(v_profile.country_code, '')) = 'UG' then
    raise exception 'Uganda must use its existing protected payment checkout.' using errcode = '42501';
  end if;

  select * into v_quote
    from public.activation_payment_quotes
   where id = p_quote_id and user_id = p_user_id
   for update;
  if not found or v_quote.used_at is not null or v_quote.expires_at <= now() then
    raise exception 'The activation quote is invalid, expired, or already used.';
  end if;
  if v_quote.country_code <> upper(coalesce(v_profile.country_code, '')) then
    raise exception 'The quote country does not match the customer profile.' using errcode = '42501';
  end if;

  select * into v_config from public.obpay_africa_country_settings
   where country_code = v_quote.country_code
     and currency = v_quote.currency
     and collection_enabled = true
   for share;
  if not found or v_config.country_code = 'UG' then
    raise exception 'ObPay collection is not enabled for this country and currency.';
  end if;

  if v_quote.payment_method <> 'mobile_money' then
    raise exception 'The quote is not for Mobile Money.';
  end if;

  select regexp_replace(coalesce(phone, ''), '[^0-9]', '', 'g')
    into v_profile_phone from public.profiles where id = p_user_id;
  v_profile_phone := public.obpay_africa_normalize_phone(v_quote.country_code, v_profile_phone);
  v_payer_phone := public.obpay_africa_normalize_phone(v_quote.country_code, p_payer_phone);
  if v_profile_phone <> v_payer_phone then
    raise exception 'The payment number must match the phone number registered to this account.';
  end if;

  if not exists (
    select 1 from public.obpay_africa_activation_prices p
     where p.country_code = v_quote.country_code
       and p.package_code = v_quote.package_code
       and p.fee_amount = v_quote.expected_amount
       and p.commission_l1_ugx = v_quote.commission_l1_ugx
       and p.commission_l2_ugx = v_quote.commission_l2_ugx
       and p.commission_l3_ugx = v_quote.commission_l3_ugx
  ) then
    raise exception 'The activation price or commission configuration has changed. Request a new quote.';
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
     fx_rate, fx_provider, fx_as_of, payer_phone, transaction_reference, status)
  values
    (p_user_id, v_quote.id, v_quote.package_code, v_quote.country_code, 'africa',
     'mobile_money', 'OBPay', 'OBPay', v_quote.expected_amount, v_quote.currency,
     v_quote.accounting_amount_ugx, v_quote.commission_l1_ugx, v_quote.commission_l2_ugx,
     v_quote.commission_l3_ugx, v_quote.fx_rate, v_quote.fx_provider, v_quote.fx_as_of,
     v_payer_phone, v_reference, 'initiating')
  returning id into v_attempt_id;

  update public.activation_payment_quotes set used_at = now() where id = v_quote.id;
  return jsonb_build_object(
    'success', true, 'attempt_id', v_attempt_id, 'reference', v_reference,
    'amount', v_quote.expected_amount, 'currency', v_quote.currency,
    'package_code', v_quote.package_code
  );
end;
$$;

revoke all on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) from public, anon, authenticated;
grant execute on function public.create_obpay_africa_activation_attempt(uuid,uuid,text) to service_role;

alter table public.obpay_africa_country_settings
  add column if not exists merchant_live_confirmed boolean not null default false,
  add column if not exists merchant_live_confirmed_at timestamptz;

-- Candidate country metadata only. No candidate is enabled by this migration.
insert into public.obpay_africa_country_settings
  (country_code, country_name, currency, phone_country_prefix, phone_national_length)
values
  ('TZ','Tanzania','TZS','255',9),
  ('KE','Kenya','KES','254',9),
  ('RW','Rwanda','RWF','250',9),
  ('BI','Burundi','BIF','257',8),
  ('NG','Nigeria','NGN','234',10),
  ('GH','Ghana','GHS','233',9),
  ('SN','Senegal','XOF','221',9),
  ('CI','Côte d’Ivoire','XOF','225',10),
  ('ZM','Zambia','ZMW','260',9),
  ('SL','Sierra Leone','SLE','232',8),
  ('CD','DR Congo','CDF','243',9),
  ('CM','Cameroon','XAF','237',9)
on conflict (country_code) do nothing;


-- Extend only the shared quote/attempt records to carry local currencies.
-- Activation submissions remain UGX-denominated internal accounting records.
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_currency_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_quotes
  drop constraint if exists activation_payment_quotes_country_group_check;
alter table public.activation_payment_quotes
  add constraint activation_payment_quotes_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','international','africa']));

alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_currency_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_currency_check
  check (currency = any (array[
    'UGX','USD','TZS','KES','RWF','BIF','NGN','GHS','XOF','ZMW','SLE','CDF','XAF'
  ]));
alter table public.activation_payment_attempts
  drop constraint if exists activation_payment_attempts_country_group_check;
alter table public.activation_payment_attempts
  add constraint activation_payment_attempts_country_group_check
  check (country_group = any (array['uganda','east_africa','other_africa','africa']));

-- Foreign-currency ObPay collections are finalized through this isolated RPC.
-- The verified activation submission stores the UGX accounting value; the attempt
-- retains the exact local currency amount used to reconcile ObPay's transaction.
create or replace function public.process_obpay_africa_activation_status(
  p_reference text,
  p_status text,
  p_amount numeric,
  p_currency text
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_attempt public.activation_payment_attempts%rowtype;
  v_activation_id uuid;
  v_event text;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Trusted payment service authorization required' using errcode = '42501';
  end if;

  select * into v_attempt
    from public.activation_payment_attempts
   where transaction_reference = btrim(p_reference)
   for update;

  if not found then
    return jsonb_build_object('success', true, 'outcome', 'unmatched_reference');
  end if;
  if v_attempt.country_code = 'UG' or v_attempt.country_group <> 'africa'
     or v_attempt.provider not in ('OBPay','OBPAY') then
    return jsonb_build_object('success', true, 'outcome', 'wrong_payment_route');
  end if;

  if p_status = 'success' then v_event := 'collection.success';
  elsif p_status = 'failed' then v_event := 'collection.failed';
  else return jsonb_build_object('success', true, 'outcome', 'still_pending');
  end if;

  if p_amount is distinct from v_attempt.expected_amount
     or upper(btrim(coalesce(p_currency,''))) <> upper(v_attempt.currency) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'ObPay status amount or currency did not match the quoted local-currency amount.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'amount_or_currency_mismatch');
  end if;

  if v_attempt.status = 'completed' then
    return jsonb_build_object('success', true, 'outcome', 'duplicate_completed_transaction',
      'activation_submission_id', v_attempt.activation_submission_id);
  end if;

  if v_attempt.status in ('failed','expired','disputed') then
    return jsonb_build_object('success', true, 'outcome', 'terminal_attempt_unchanged',
      'status', v_attempt.status);
  end if;

  if v_event = 'collection.failed' then
    update public.activation_payment_attempts
       set status = 'failed', completed_at = now(), updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'collection_failed');
  end if;

  perform pg_advisory_xact_lock(hashtextextended(v_attempt.user_id::text, 0));
  if exists (
    select 1 from public.activation_payment_submissions a
     where a.user_id = v_attempt.user_id and a.status in ('pending','verified')
  ) then
    update public.activation_payment_attempts
       set status = 'disputed',
           failure_reason = 'A pending or active activation already exists for this member.',
           updated_at = now()
     where id = v_attempt.id;
    return jsonb_build_object('success', true, 'outcome', 'member_already_has_activation');
  end if;

  insert into public.activation_payment_submissions
    (user_id, amount, currency, payment_method, payment_reference, status,
     package_code, country_code, country_group, accounting_amount_ugx,
     commission_l1_ugx, commission_l2_ugx, commission_l3_ugx,
     fx_rate, fx_provider, fx_as_of, payer_phone, quote_id,
     payment_provider, provider_transaction_id, verification_source)
  values
    (v_attempt.user_id, v_attempt.accounting_amount_ugx, 'UGX', 'mobile_money',
     v_attempt.transaction_reference, 'pending', v_attempt.package_code,
     v_attempt.country_code, 'africa', v_attempt.accounting_amount_ugx,
     v_attempt.commission_l1_ugx, v_attempt.commission_l2_ugx, v_attempt.commission_l3_ugx,
     v_attempt.fx_rate, v_attempt.fx_provider, v_attempt.fx_as_of, v_attempt.payer_phone,
     v_attempt.quote_id, 'OBPay', v_attempt.transaction_reference, 'obpay_africa_status_lookup')
  returning id into v_activation_id;

  update public.activation_payment_attempts
     set status = 'completed',
         provider_transaction_id = coalesce(provider_transaction_id, transaction_reference),
         activation_submission_id = v_activation_id,
         completed_at = now(),
         updated_at = now()
   where id = v_attempt.id;

  update public.activation_payment_submissions
     set status = 'verified', reviewed_at = now(), activated_at = now()
   where id = v_activation_id;

  insert into public.email_outbox
    (user_id, recipient_email, subject, html_body, text_body, status,
     activation_submission_id, idempotency_key)
  select a.user_id, coalesce(p.contact_email, u.email),
    'Payruxa activation confirmed',
    '<p>Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.</p>',
    'Your ' || upper(a.package_code) || ' activation payment was confirmed by ObPay. Your account is active.',
    'pending', a.id, 'activation_obpay_africa_confirmation_email:' || a.id::text
    from public.activation_payment_submissions a
    join public.profiles p on p.id = a.user_id
    left join auth.users u on u.id = a.user_id
   where a.id = v_activation_id and coalesce(p.contact_email, u.email) is not null
  on conflict (idempotency_key) do nothing;

  return jsonb_build_object('success', true, 'outcome', 'activated',
    'activation_submission_id', v_activation_id);
end;
$$;

revoke all on function public.process_obpay_africa_activation_status(text,text,numeric,text) from public, anon, authenticated;
grant execute on function public.process_obpay_africa_activation_status(text,text,numeric,text) to service_role;
