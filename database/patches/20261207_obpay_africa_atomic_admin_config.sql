-- Add an atomic service-only write path for Africa country settings, pricing,
-- and the corresponding admin audit record.
begin;

do $$
begin
  if to_regclass('public.obpay_africa_country_settings') is null
     or to_regclass('public.obpay_africa_activation_prices') is null
     or to_regclass('public.admin_audit_logs') is null then
    raise exception 'Required Africa settings or admin audit table is missing.';
  end if;
end;
$$;

create or replace function public.update_obpay_africa_country_config(
  p_country_code text,
  p_currency text,
  p_pricing_region text,
  p_commission_l1_ugx numeric,
  p_commission_l2_ugx numeric,
  p_commission_l3_ugx numeric,
  p_collection_enabled boolean,
  p_merchant_live_confirmed boolean,
  p_admin_id uuid
) returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_code text := upper(btrim(coalesce(p_country_code, '')));
  v_country public.obpay_africa_country_settings%rowtype;
begin
  if coalesce(auth.role(), '') <> 'service_role' then
    raise exception 'Service role required.' using errcode = '42501';
  end if;

  if p_admin_id is null or not exists (
    select 1
      from auth.users u
     where u.id = p_admin_id
       and u.raw_app_meta_data ->> 'role' = 'admin'
  ) then
    raise exception 'Administrator identity is invalid.' using errcode = '42501';
  end if;

  if v_code !~ '^[A-Z]{2}$' or v_code = 'UG'
     or p_currency is null
     or p_pricing_region is null
     or p_pricing_region not in ('east_africa', 'other_africa', 'international')
     or p_commission_l1_ugx is null or p_commission_l1_ugx < 0
     or p_commission_l1_ugx > 1000000000 or p_commission_l1_ugx <> trunc(p_commission_l1_ugx)
     or p_commission_l2_ugx is null or p_commission_l2_ugx < 0
     or p_commission_l2_ugx > 1000000000 or p_commission_l2_ugx <> trunc(p_commission_l2_ugx)
     or p_commission_l3_ugx is null or p_commission_l3_ugx < 0
     or p_commission_l3_ugx > 1000000000 or p_commission_l3_ugx <> trunc(p_commission_l3_ugx)
     or p_collection_enabled is null
     or p_merchant_live_confirmed is null then
    raise exception 'Invalid Africa country configuration.' using errcode = '22023';
  end if;

  select *
    into v_country
    from public.obpay_africa_country_settings
   where country_code = v_code
   for update;

  if not found then
    raise exception 'Unknown Africa country.' using errcode = '22023';
  end if;
  if v_country.currency is distinct from p_currency then
    raise exception 'Country currency changed during the configuration update.' using errcode = '22023';
  end if;
  if p_collection_enabled and not p_merchant_live_confirmed then
    raise exception 'Merchant support must be confirmed before enabling collections.' using errcode = '22023';
  end if;
  if p_collection_enabled and v_country.currency = 'USD' then
    raise exception 'USD wallet is not available for local mobile-money collections.' using errcode = '22023';
  end if;

  update public.obpay_africa_country_settings
     set pricing_region = p_pricing_region,
         collection_enabled = p_collection_enabled,
         payout_enabled = false,
         merchant_live_confirmed = p_merchant_live_confirmed,
         merchant_live_confirmed_at = case
           when p_merchant_live_confirmed then now()
           else null
         end,
         updated_at = now(),
         updated_by = p_admin_id
   where country_code = v_code
   returning * into v_country;

  insert into public.obpay_africa_activation_prices (
    country_code, package_code, commission_l1_ugx, commission_l2_ugx,
    commission_l3_ugx, updated_at, updated_by
  ) values (
    v_code, 'activation', p_commission_l1_ugx, p_commission_l2_ugx,
    p_commission_l3_ugx, now(), p_admin_id
  )
  on conflict (country_code, package_code) do update
     set commission_l1_ugx = excluded.commission_l1_ugx,
         commission_l2_ugx = excluded.commission_l2_ugx,
         commission_l3_ugx = excluded.commission_l3_ugx,
         updated_at = excluded.updated_at,
         updated_by = excluded.updated_by;

  insert into public.admin_audit_logs (
    admin_id, action, target_type, target_id, details
  ) values (
    p_admin_id, 'obpay_africa_country_config_updated', 'payment_country', null,
    jsonb_build_object(
      'country_code', v_code,
      'currency', p_currency,
      'pricing_region', p_pricing_region,
      'collection_enabled', p_collection_enabled,
      'payout_enabled', false,
      'merchant_live_confirmed', p_merchant_live_confirmed
    )
  );

  return jsonb_build_object('country', to_jsonb(v_country));
end;
$$;

revoke all on function public.update_obpay_africa_country_config(
  text, text, text, numeric, numeric, numeric, boolean, boolean, uuid
) from public, anon, authenticated;
grant execute on function public.update_obpay_africa_country_config(
  text, text, text, numeric, numeric, numeric, boolean, boolean, uuid
) to service_role;

commit;
