begin;

create table if not exists public.activation_global_activation_price_history (
  id uuid primary key default gen_random_uuid(),
  country_code text not null,
  currency text not null,
  package_code text not null,
  fee_amount numeric(20,2) not null,
  commission_l1_ugx numeric(20,2) not null,
  commission_l2_ugx numeric(20,2) not null,
  commission_l3_ugx numeric(20,2) not null,
  changed_by uuid references auth.users(id),
  changed_at timestamptz not null default now()
);

alter table public.activation_global_activation_price_history enable row level security;
revoke all on public.activation_global_activation_price_history
  from public, anon, authenticated;
grant all on public.activation_global_activation_price_history to service_role;

commit;
