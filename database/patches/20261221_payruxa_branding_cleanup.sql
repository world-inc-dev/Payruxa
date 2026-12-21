-- Payruxa branding cleanup for database-generated notifications and ledger descriptions.
-- Safe to re-run: changes only the exact legacy brand text inside public function bodies
-- and pending email-outbox content. It does not alter payment amounts, references,
-- wallet balances, commissions, activation eligibility, or payout behavior.

begin;

do $$
declare
  r record;
  v_definition text;
begin
  for r in
    select p.oid
      from pg_proc p
      join pg_namespace n on n.oid = p.pronamespace
     where n.nspname = 'public'
       and p.prosrc like '%GenZBag%'
  loop
    v_definition := pg_get_functiondef(r.oid);
    execute replace(v_definition, 'GenZBag', 'Payruxa');
  end loop;
end $$;

update public.email_outbox
   set subject = replace(subject, 'GenZBag', 'Payruxa'),
       html_body = replace(html_body, 'GenZBag', 'Payruxa'),
       text_body = replace(text_body, 'GenZBag', 'Payruxa')
 where status = 'pending'
   and (
     subject like '%GenZBag%'
     or html_body like '%GenZBag%'
     or text_body like '%GenZBag%'
   );

commit;
