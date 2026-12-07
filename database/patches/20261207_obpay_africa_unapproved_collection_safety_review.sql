-- REVIEW ONLY: this patch disables Africa collection flags until the exact
-- country/currency/mobile-network approval evidence is documented.
-- Do not execute until an authorized production owner confirms the
-- operational impact for the 53 affected rows.

begin;

do $$
begin
  if to_regclass('public.obpay_africa_country_settings') is null
     or to_regclass('public.admin_audit_logs') is null then
    raise exception 'Required Africa or audit tables are missing.';
  end if;
end
$$;

update public.obpay_africa_country_settings
   set collection_enabled = false,
       merchant_live_confirmed = false,
       merchant_live_confirmed_at = null,
       payout_enabled = false,
       updated_at = now()
 where country_code <> 'UG';

rollback;
