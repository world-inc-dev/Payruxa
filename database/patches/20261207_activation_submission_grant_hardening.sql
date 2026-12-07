-- REVIEW ONLY: the production ACL audit found non-read privileges granted
-- to authenticated on activation submissions. Do not execute until reviewed.
begin;

do $$
begin
  if to_regclass('public.activation_payment_submissions') is null then
    raise exception 'Required table public.activation_payment_submissions does not exist.';
  end if;
end;
$$;

revoke maintain, references, trigger, truncate
  on table public.activation_payment_submissions
  from authenticated;

grant select on table public.activation_payment_submissions to authenticated;

commit;
