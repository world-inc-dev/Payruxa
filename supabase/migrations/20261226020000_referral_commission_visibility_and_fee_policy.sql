-- Commission visibility is gated by activation; commission accrual is unchanged.
-- Apply the agreed tiered fee to referral-wallet withdrawals only.
-- Task withdrawal pricing is intentionally unchanged.

-- Direct table reads must follow the same activation visibility rule as the RPCs.
-- Commission accrual and ledger credits remain available to unactivated uplines.
ALTER POLICY activation_commission_read_own_or_admin
ON public.activation_commission_transactions
USING (
  (recipient_user_id = (SELECT auth.uid()) AND public.current_user_is_activated())
  OR (((SELECT auth.jwt()) -> 'app_metadata' ->> 'role') = 'admin')
);

CREATE OR REPLACE FUNCTION public.get_my_referral_commission_history()
 RETURNS TABLE(created_at timestamptz, amount numeric, direction text, note text, reference_id uuid)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 select rl.created_at,rl.amount,rl.direction,rl.note,rl.reference_id
 from public.reward_ledger rl
 where rl.user_id=auth.uid()
   and rl.entry_type='referral_commission'
   and auth.uid() is not null
   and public.current_user_is_activated()
 order by rl.created_at desc
 limit 50;
$function$;

CREATE OR REPLACE FUNCTION public.get_my_referral_commission_summary()
 RETURNS TABLE(total_credited numeric, total_debited numeric, net_commission numeric, commission_count bigint)
 LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $function$
 select
  coalesce(sum(case when direction='credit' then amount else 0 end),0),
  coalesce(sum(case when direction='debit' then amount else 0 end),0),
  coalesce(sum(case when direction='credit' then amount else -amount end),0),
  count(*) filter(where direction='credit')
 from public.reward_ledger
 where user_id=auth.uid()
   and entry_type='referral_commission'
   and auth.uid() is not null
   and public.current_user_is_activated();
$function$;

CREATE OR REPLACE FUNCTION public.create_withdrawal_request(p_amount numeric, p_network text, p_mobile_number text)
 RETURNS jsonb
 LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_network text := lower(trim(coalesce(p_network, '')));
  v_mobile text := regexp_replace(coalesce(p_mobile_number, ''), '[^0-9+]', '', 'g');
  v_balance numeric(14,2);
  v_direct_active integer;
  v_request_id uuid;
  v_fee numeric(14,2);
  v_total numeric(14,2);
begin
  if v_user is null then raise exception 'Sign in is required' using errcode = '42501'; end if;
  if not public.current_user_is_activated() then raise exception 'Your account must be activated before requesting a withdrawal'; end if;
  if p_amount is null or p_amount < 21000 or p_amount <> trunc(p_amount) then
    raise exception 'Enter a whole-number withdrawal amount of at least UGX 21,000';
  end if;
  if v_network not in ('mtn', 'airtel') then raise exception 'Choose MTN or Airtel Mobile Money'; end if;
  if length(v_mobile) < 9 or length(v_mobile) > 16 then raise exception 'Enter a valid mobile money number'; end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 0));

  select count(*)::integer into v_direct_active
  from public.referrals r
  where r.referrer_id = v_user and r.status = 'qualified'
    and exists (
      select 1 from public.activation_payment_submissions a
      where a.user_id = r.referred_user_id and a.status = 'verified'
    );
  if v_direct_active < 3 then raise exception 'You need at least 3 active direct referrals before withdrawing'; end if;

  v_fee := case when p_amount < 50000 then 1000 else 1500 + round(p_amount * 0.005, 0) end;
  v_total := p_amount + v_fee;

  select coalesce(sum(case when direction = 'credit' then amount else -amount end), 0)
  into v_balance
  from public.reward_ledger
  where user_id = v_user and currency = 'UGX'
    and entry_type in ('referral_commission','withdrawal_debit','withdrawal_reversal','voucher_purchase','client_activation_debit');

  if v_total > v_balance then
    raise exception 'Your Available Balance must cover the requested payout plus its service fee. Required: UGX %, available: UGX %',
      to_char(v_total, 'FM999,999,999'), to_char(greatest(v_balance, 0), 'FM999,999,999');
  end if;

  if exists (
    select 1 from public.withdrawal_requests
    where user_id = v_user and currency = 'UGX'
      and status in ('pending', 'under_review', 'approved', 'processing')
      and coalesce(payout_details->>'withdrawal_type', 'referral') <> 'task'
  ) then raise exception 'You already have a referral-wallet withdrawal request being processed'; end if;

  insert into public.withdrawal_requests(user_id, amount, currency, payout_method, payout_details, status)
  values (
    v_user, p_amount, 'UGX', 'mobile_money',
    jsonb_build_object(
      'withdrawal_type', 'referral',
      'network', v_network,
      'mobile_number', v_mobile,
      'service_fee', v_fee,
      'fee_policy', 'UGX 1,000 below UGX 50,000; UGX 1,500 plus 0.5% at or above UGX 50,000',
      'fee_source', 'available_balance',
      'fee_from_available_balance', true,
      'net_receive', p_amount,
      'total_deducted', v_total,
      'available_balance_deduction', v_total,
      'payout_amount', p_amount
    ), 'pending'
  ) returning id into v_request_id;

  insert into public.reward_ledger(user_id, entry_type, direction, amount, currency, reference_type, reference_id, idempotency_key, note)
  values (v_user, 'withdrawal_debit', 'debit', p_amount, 'UGX', 'withdrawal_request', v_request_id,
    'withdrawal-debit:' || v_request_id::text,
    'Requested referral payout amount reserved in full; recipient is due the exact requested amount.');

  insert into public.reward_ledger(user_id, entry_type, direction, amount, currency, reference_type, reference_id, idempotency_key, note)
  values (v_user, 'withdrawal_debit', 'debit', v_fee, 'UGX', 'withdrawal_fee', v_request_id,
    'withdrawal-fee-debit:' || v_request_id::text,
    'Tiered referral withdrawal service fee deducted separately from Available Balance.');

  return jsonb_build_object(
    'success', true, 'request_id', v_request_id, 'amount', p_amount,
    'service_fee', v_fee, 'fee_source', 'available_balance',
    'fee_from_available_balance', true, 'net_receive', p_amount,
    'total_deducted', v_total, 'available_balance_deduction', v_total, 'status', 'pending'
  );
end;
$function$;
