-- REVIEW ONLY: the production verification query found that the installed
-- activation-attempt country-group constraint omits the existing
-- 'international' value. Do not execute until reviewed and authorized.
begin;

do $$
declare
  v_invalid_rows bigint;
begin
  if to_regclass('public.activation_payment_attempts') is null then
    raise exception 'Required table public.activation_payment_attempts does not exist.';
  end if;

  if not exists (
    select 1
      from pg_constraint
     where conrelid = 'public.activation_payment_attempts'::regclass
       and conname = 'activation_payment_attempts_country_group_check'
       and pg_get_constraintdef(oid) ilike '%international%'
  ) then
    select count(*)
      into v_invalid_rows
      from public.activation_payment_attempts
     where country_group is not null
       and country_group not in ('uganda','east_africa','other_africa','international','africa');

    if v_invalid_rows > 0 then
      raise exception
        'Corrective migration stopped: % existing attempts have unsupported country_group values.',
        v_invalid_rows;
    end if;

    alter table public.activation_payment_attempts
      drop constraint if exists activation_payment_attempts_country_group_check;
    alter table public.activation_payment_attempts
      add constraint activation_payment_attempts_country_group_check
      check (country_group = any (array[
        'uganda','east_africa','other_africa','international','africa'
      ]));
  end if;
end;
$$;

commit;
