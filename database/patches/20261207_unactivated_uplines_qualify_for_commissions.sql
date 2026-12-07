-- Referral commissions are earned by the eligible upline in each position,
-- whether or not that upline has activated their own account.
-- Keep cycle/self-referral checks, country/package snapshots, idempotency,
-- and the configured amount for each level unchanged.

do $migration$
declare
  v_name text;
  v_oid oid;
  v_definition text;
  v_updated text;
  v_changed integer := 0;
begin
  foreach v_name in array array[
    'process_package_activation_verified',
    'handle_genzbag_activation_verified'
  ] loop
    select p.oid, pg_get_functiondef(p.oid)
      into v_oid, v_definition
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.proname = v_name
     order by p.oid desc
     limit 1;

    if v_oid is null then
      raise exception 'Required referral trigger function % was not found', v_name;
    end if;

    v_updated := regexp_replace(
      v_definition,
      'and exists \(\s*select 1\s*from public\.activation_payment_submissions a\s*where a\.user_id = v_parent\s*and a\.status = ''verified''\s*\)',
      'and exists (select 1 from public.profiles eligible_upline where eligible_upline.id = v_parent)',
      'g'
    );

    v_updated := regexp_replace(
      v_updated,
      'and exists \(\s*select 1\s*from public\.activation_payment_submissions\s*where user_id = v_parent\s*and status = ''verified''\s*\)',
      'and exists (select 1 from public.profiles eligible_upline where eligible_upline.id = v_parent)',
      'g'
    );

    if v_updated = v_definition then
      raise exception 'Expected activation eligibility check was not found in %; no change applied', v_name;
    end if;

    execute v_updated;
    v_changed := v_changed + 1;
  end loop;

  if v_changed <> 2 then
    raise exception 'Expected to update both referral trigger functions; updated %', v_changed;
  end if;
end
$migration$;
