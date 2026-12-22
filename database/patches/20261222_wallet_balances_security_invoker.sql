-- Prevent the wallet_balances view from bypassing reward_ledger RLS.
-- Signed-in members should see only their own wallet rows (admins retain
-- access according to the underlying reward_ledger policies).
CREATE OR REPLACE VIEW public.wallet_balances
WITH (security_invoker = true)
AS
SELECT
  user_id,
  currency,
  COALESCE(SUM(CASE WHEN direction = 'credit' THEN amount ELSE -amount END), 0)::numeric(14,2) AS balance
FROM public.reward_ledger
GROUP BY user_id, currency;
