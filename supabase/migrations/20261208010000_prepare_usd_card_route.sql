begin;

update public.activation_global_payment_providers
   set webhook_event_names = array[
     'collection.success',
     'collection.failed'
   ],
   checkout_hosts = '{}',
   enabled = false,
   updated_at = now()
 where provider_code = 'obpay';

insert into public.activation_global_activation_prices
  (country_code, currency, package_code, fee_amount,
   commission_l1_ugx, commission_l2_ugx, commission_l3_ugx)
values
  ('US', 'USD', 'activation', 10.00, 0, 0, 0)
on conflict (country_code, currency, package_code) do update
   set fee_amount = excluded.fee_amount,
       updated_at = now();

insert into public.activation_global_payment_routes
  (country_code, currency, provider_code, payment_method, display_name,
   network_code, provider_network_code, hosted_checkout, enabled,
   merchant_approved, merchant_approval_reference, merchant_approved_at,
   live_tested, live_test_reference, live_tested_at, live_tested_by)
values
  ('US', 'USD', 'obpay', 'card', 'Bank Card',
   null, null, true, false,
   false, null, null,
   false, null, null, null)
on conflict do nothing;

commit;
