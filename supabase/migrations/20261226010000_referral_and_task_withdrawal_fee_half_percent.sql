CREATE OR REPLACE FUNCTION public.create_task_withdrawal_request(p_task_id uuid, p_amount numeric, p_network text, p_mobile_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_user uuid := auth.uid();
  v_task public.tasks%rowtype;
  v_network text := lower(trim(coalesce(p_network,'')));
  v_mobile text := regexp_replace(coalesce(p_mobile_number,''),'[^0-9+]','','g');
  v_task_balance numeric(14,2);
  v_available_balance numeric(14,2);
  v_fee numeric(14,2);
  v_total numeric(14,2);
  v_request uuid;
begin
  if v_user is null then raise exception 'Sign in is required' using errcode='42501'; end if;
  if not public.current_user_is_activated() then raise exception 'Your account must be activated before requesting a withdrawal'; end if;
  if p_task_id is null then raise exception 'Choose a task'; end if;
  if p_amount is null or p_amount < 230000 or p_amount <> trunc(p_amount) then
    raise exception 'Each task must independently have a payout amount of at least UGX 230,000';
  end if;
  if v_network not in ('mtn','airtel') then raise exception 'Choose MTN or Airtel Mobile Money'; end if;
  if length(v_mobile)<9 or length(v_mobile)>16 then raise exception 'Enter a valid mobile money number'; end if;

  -- Use the same per-member lock as referral withdrawals so simultaneous requests
  -- cannot spend the same Available Balance fee funds twice.
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text,0));

  select * into v_task from public.tasks where id=p_task_id;
  if not found or v_task.currency<>'UGX' then raise exception 'This task is not eligible for UGX withdrawal'; end if;
  if not exists(select 1 from public.task_submissions where task_id=p_task_id and user_id=v_user and status='approved') then
    raise exception 'You have no approved earnings for this task'; end if;

  select coalesce(sum(case
    when entry_type='task_reward' and direction='credit' then amount
    when entry_type='task_reward' and direction='debit' then -amount
    when entry_type='task_withdrawal_debit' and direction='debit' then -amount
    when entry_type='task_withdrawal_debit' and direction='credit' then amount
    when entry_type='task_withdrawal_reversal' and direction='credit' then amount
    when entry_type='task_withdrawal_reversal' and direction='debit' then -amount
    else 0 end),0)
    into v_task_balance
    from public.reward_ledger
   where user_id=v_user and task_id=p_task_id and currency='UGX';

  select coalesce(sum(case when direction='credit' then amount else -amount end),0)
    into v_available_balance
    from public.reward_ledger
   where user_id=v_user and currency='UGX'
     and entry_type in ('referral_commission','withdrawal_debit','withdrawal_reversal','voucher_purchase','client_activation_debit');

  v_fee:=round(p_amount*0.005,0);
  v_total:=p_amount+v_fee;

  if p_amount>v_task_balance then
    raise exception 'This task has UGX % available; the requested payout exceeds that task balance',
      to_char(greatest(v_task_balance,0),'FM999,999,999');
  end if;
  if v_fee>v_available_balance then
    raise exception 'Your Available Balance needs UGX % to cover this task withdrawal service fee; current Available Balance: UGX %',
      to_char(v_fee,'FM999,999,999'),to_char(greatest(v_available_balance,0),'FM999,999,999');
  end if;

  if exists(select 1 from public.withdrawal_requests
             where user_id=v_user and currency='UGX'
               and status in ('pending','under_review','approved','processing')
               and payout_details->>'withdrawal_type'='task'
               and payout_details->>'task_id'=p_task_id::text) then
    raise exception 'This task already has a withdrawal request being processed';
  end if;

  insert into public.withdrawal_requests(user_id,amount,currency,payout_method,payout_details,status)
  values(v_user,p_amount,'UGX','mobile_money',
    jsonb_build_object(
      'withdrawal_type','task',
      'task_id',p_task_id,
      'task_title',v_task.title,
      'network',v_network,
      'mobile_number',v_mobile,
      'service_fee',v_fee,
      'fee_rate_percent',0.5,
      'fee_source','available_balance',
      'fee_from_available_balance',true,
      'task_amount_reserved',p_amount,
      'net_receive',p_amount,
      'total_deducted',v_total,
      'task_balance_deduction',p_amount,
      'available_balance_deduction',v_fee
    ),
    'pending')
  returning id into v_request;

  insert into public.reward_ledger(user_id,entry_type,direction,amount,currency,task_id,reference_type,reference_id,idempotency_key,note)
  values(v_user,'task_withdrawal_debit','debit',p_amount,'UGX',p_task_id,'withdrawal_request',v_request,
    'task-withdrawal-debit:'||v_request::text,
    'Task-specific payout amount reserved in full for '||v_task.title);

  insert into public.reward_ledger(user_id,entry_type,direction,amount,currency,reference_type,reference_id,idempotency_key,note)
  values(v_user,'withdrawal_debit','debit',v_fee,'UGX','withdrawal_fee',v_request,
    'withdrawal-fee-debit:'||v_request::text,
    'Payruxa 0.5% task withdrawal service fee charged separately from Available Balance for '||v_task.title);

  return jsonb_build_object(
    'success',true,
    'request_id',v_request,
    'task_id',p_task_id,
    'amount',p_amount,
    'service_fee',v_fee,
    'fee_rate_percent',0.5,
    'fee_source','available_balance',
    'net_receive',p_amount,
    'total_deducted',v_total,
    'task_balance_deduction',p_amount,
    'available_balance_deduction',v_fee,
    'status','pending'
  );
end;
$function$
;

CREATE OR REPLACE FUNCTION public.create_withdrawal_request(p_amount numeric, p_network text, p_mobile_number text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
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
  if v_user is null then
    raise exception 'Sign in is required' using errcode = '42501';
  end if;
  if not public.current_user_is_activated() then
    raise exception 'Your account must be activated before requesting a withdrawal';
  end if;
  if p_amount is null or p_amount < 21000 or p_amount <> trunc(p_amount) then
    raise exception 'Enter a whole-number withdrawal amount of at least UGX 21,000';
  end if;
  if v_network not in ('mtn', 'airtel') then
    raise exception 'Choose MTN or Airtel Mobile Money';
  end if;
  if length(v_mobile) < 9 or length(v_mobile) > 16 then
    raise exception 'Enter a valid mobile money number';
  end if;

  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 0));

  select count(*)::integer
    into v_direct_active
    from public.referrals r
   where r.referrer_id = v_user
     and r.status = 'qualified'
     and exists (
       select 1
         from public.activation_payment_submissions a
        where a.user_id = r.referred_user_id
          and a.status = 'verified'
     );

  if v_direct_active < 3 then
    raise exception 'You need at least 3 active direct referrals before withdrawing';
  end if;

  v_fee := round(p_amount * 0.005, 0);
  v_total := p_amount + v_fee;

  select coalesce(sum(case when direction = 'credit' then amount else -amount end), 0)
    into v_balance
    from public.reward_ledger
   where user_id = v_user
     and currency = 'UGX'
     and entry_type in (
       'referral_commission',
       'withdrawal_debit',
       'withdrawal_reversal',
       'voucher_purchase',
       'client_activation_debit'
     );

  if v_total > v_balance then
    raise exception
      'Your Available Balance must cover the requested payout plus its 0.5%% service fee. Required: UGX %, available: UGX %',
      to_char(v_total, 'FM999,999,999'),
      to_char(greatest(v_balance, 0), 'FM999,999,999');
  end if;

  if exists (
    select 1
      from public.withdrawal_requests
     where user_id = v_user
       and currency = 'UGX'
       and status in ('pending', 'under_review', 'approved', 'processing')
       and coalesce(payout_details->>'withdrawal_type', 'referral') <> 'task'
  ) then
    raise exception 'You already have a referral-wallet withdrawal request being processed';
  end if;

  insert into public.withdrawal_requests
    (user_id, amount, currency, payout_method, payout_details, status)
  values
    (
      v_user,
      p_amount,
      'UGX',
      'mobile_money',
      jsonb_build_object(
        'withdrawal_type', 'referral',
        'network', v_network,
        'mobile_number', v_mobile,
        'service_fee', v_fee,
        'fee_rate_percent', 0.5,
        'fee_source', 'available_balance',
        'fee_from_available_balance', true,
        'net_receive', p_amount,
        'total_deducted', v_total,
        'available_balance_deduction', v_total,
        'payout_amount', p_amount
      ),
      'pending'
    )
  returning id into v_request_id;

  insert into public.reward_ledger
    (user_id, entry_type, direction, amount, currency, reference_type,
     reference_id, idempotency_key, note)
  values
    (v_user, 'withdrawal_debit', 'debit', p_amount, 'UGX',
     'withdrawal_request', v_request_id,
     'withdrawal-debit:' || v_request_id::text,
     'Requested referral payout amount reserved in full; recipient is due the exact requested amount.');

  insert into public.reward_ledger
    (user_id, entry_type, direction, amount, currency, reference_type,
     reference_id, idempotency_key, note)
  values
    (v_user, 'withdrawal_debit', 'debit', v_fee, 'UGX',
     'withdrawal_fee', v_request_id,
     'withdrawal-fee-debit:' || v_request_id::text,
     '0.5% referral withdrawal service fee deducted separately from Available Balance.');

  return jsonb_build_object(
    'success', true,
    'request_id', v_request_id,
    'amount', p_amount,
    'service_fee', v_fee,
    'fee_rate_percent', 0.5,
    'fee_source', 'available_balance',
    'fee_from_available_balance', true,
    'net_receive', p_amount,
    'total_deducted', v_total,
    'available_balance_deduction', v_total,
    'status', 'pending'
  );
end;
$function$
;
