create or replace function public.enqueue_activation_commission_email()
returns trigger
language plpgsql
security definer
set search_path to ''
as $function$
declare
  v_package text := upper(coalesce(new.metadata->>'package', 'ACTIVATION'));
  v_amount text := to_char(new.amount_ugx, 'FM999,999,999,999');
  v_member_name text;
  v_subject text;
  v_html text;
  v_text text;
begin
  if new.event_type <> 'credit' then
    return new;
  end if;

  select coalesce(
           case
             when new.commission_level = 1 then
               coalesce(nullif(btrim(activated.username), ''), nullif(btrim(activated.full_name), ''))
             else
               coalesce(nullif(btrim(upline.username), ''), nullif(btrim(upline.full_name), ''))
           end,
           'a member'
         )
    into v_member_name
    from public.activation_payment_submissions a
    left join public.profiles activated on activated.id = a.user_id
    left join public.profiles recipient on recipient.id = new.recipient_user_id
    left join public.profiles upline on upline.id = recipient.referred_by
   where a.id = new.activation_submission_id;

  v_member_name := coalesce(v_member_name, 'a member');
  v_subject := 'Hooray! You''ve earned UGX ' || v_amount || ' from @' || replace(replace(v_member_name, E'\r', ''), E'\n', '') || '! 🎉';
  v_html :=
    '<div style="margin:0;padding:36px 16px;background:#f5f7fb;font-family:Arial,Helvetica,sans-serif;color:#172033;">' ||
      '<div style="max-width:560px;margin:0 auto;background:#ffffff;border:1px solid #e8edf4;border-radius:18px;overflow:hidden;">' ||
        '<div style="padding:28px 28px 18px;text-align:center;background:linear-gradient(110deg,#C9C6FF 0%,#FFC9E8 35%,#FFF3B0 70%,#C8F7D4 100%);">' ||
          '<div style="font-size:25px;font-weight:800;letter-spacing:.3px;color:#172033;">Payruxa</div>' ||
        '</div>' ||
        '<div style="padding:32px 28px;text-align:center;">' ||
          '<div style="font-size:34px;line-height:1.2;">🎉</div>' ||
          '<h1 style="margin:14px 0 12px;font-size:23px;line-height:1.35;color:#172033;">Hooray!</h1>' ||
          '<p style="margin:0 0 18px;font-size:16px;line-height:1.6;color:#39445a;">Hello there,</p>' ||
          '<p style="margin:0;font-size:17px;line-height:1.7;color:#39445a;">You''ve just earned <strong style="color:#111827;">UGX ' || v_amount || '</strong> from <strong>@' ||
            replace(replace(replace(v_member_name, '&', '&amp;'), '<', '&lt;'), '>', '&gt;') || '</strong>!</p>' ||
          '<p style="margin:18px 0 0;font-size:14px;line-height:1.7;color:#687386;">Your Level ' || new.commission_level::text ||
            ' referral commission has been successfully credited to your Payruxa wallet following an account activation in your referral network.</p>' ||
          '<p style="margin:18px 0 0;font-size:14px;line-height:1.7;color:#687386;">Keep growing your network and welcoming new members to Payruxa. Thank you for being part of our digital journey.</p>' ||
        '</div>' ||
        '<div style="padding:18px 24px;text-align:center;border-top:1px solid #edf0f5;color:#778196;font-size:12px;">Payruxa Team<br>© 2026 Payruxa</div>' ||
      '</div>' ||
    '</div>';
  v_text := 'Hooray!' || E'\n\n' ||
    'Hello there,' || E'\n\n' ||
    'You''ve just earned UGX ' || v_amount || ' from @' || v_member_name || '!' || E'\n\n' ||
    'Your Level ' || new.commission_level::text ||
    ' referral commission has been successfully credited to your Payruxa wallet following an account activation in your referral network.' || E'\n\n' ||
    'Keep growing your network and welcoming new members to Payruxa. Thank you for being part of our digital journey.' || E'\n\n' ||
    'Payruxa Team' || E'\n' || '© 2026 Payruxa';

  insert into public.email_outbox
    (user_id, recipient_email, subject, html_body, text_body, status,
     activation_submission_id, idempotency_key)
  select new.recipient_user_id,
         coalesce(recipient.contact_email, recipient_auth.email),
         v_subject,
         v_html,
         v_text,
         'pending',
         new.activation_submission_id,
         'activation_commission_email:' || new.activation_submission_id::text ||
         ':L' || new.commission_level::text
    from public.profiles recipient
    left join auth.users recipient_auth on recipient_auth.id = recipient.id
   where recipient.id = new.recipient_user_id
     and coalesce(recipient.contact_email, recipient_auth.email) is not null
  on conflict (idempotency_key) do nothing;

  return new;
end;
$function$;

revoke all on function public.enqueue_activation_commission_email() from public, anon, authenticated;

drop trigger if exists activation_commission_email_outbox on public.activation_commission_transactions;
create trigger activation_commission_email_outbox
after insert on public.activation_commission_transactions
for each row
when (new.event_type = 'credit')
execute function public.enqueue_activation_commission_email();