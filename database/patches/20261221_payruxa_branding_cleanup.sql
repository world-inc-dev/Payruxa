-- Payruxa branding cleanup for activation notifications and ledger descriptions.
-- Safe to re-run: only replaces legacy brand text in existing function definitions
-- and pending activation emails. No balances, references, pricing, or payout logic change.

begin;

do $$
declare
  v_definition text;
  v_signature regprocedure;
begin
  v_signature := 'public.process_obpay_activation_status(text,text,numeric,text)'::regprocedure;
  v_definition := pg_get_functiondef(v_signature);
  execute replace(v_definition, 'GenZBag', 'Payruxa');

  v_signature := 'public.process_package_activation_verified()'::regprocedure;
  v_definition := pg_get_functiondef(v_signature);
  execute replace(v_definition, 'GenZBag', 'Payruxa');

  v_signature := 'public.handle_genzbag_activation_verified()'::regprocedure;
  v_definition := pg_get_functiondef(v_signature);
  execute replace(v_definition, 'GenZBag', 'Payruxa');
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
